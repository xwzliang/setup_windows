#requires -Version 5.1
<#
.SYNOPSIS
Manages and starts games configured in games\games.txt.

.DESCRIPTION
Use game.cmd (default action: start).

Copy games\games.example.txt to games\games.txt and list one game per line:
  alias = exe (full path, or just a filename in common game folders)

Generated files under games\generated\ (program_aliases.json and
pinned_games.txt) are refreshed automatically when game.cmd runs.

Actions:
  start / launch  snapshots state (when configured) and launches via Launch-Game.ps1
  stop / close    closes the running game gracefully, then force-stops if still open
                  (omit alias to search games.txt first, then common game folders)
  kill            force-stops the running game immediately
  list            lists configured aliases, resolved paths, and whether found
  sync            regenerates games\generated\ from games\games.txt
  check           previews the startup-pin matching rule (forwards to GameStartupPin.ps1)
  pin             manages the global startup-pin watcher [install|status|remove|check|watch]
  watch           runs the global startup-pin watcher loop (used by logon autostart)
  install         installs the startup-pin watcher, writes the Startup centring
                  autostart and Desktop launcher for the game
  status          shows what is installed and running for the game
  remove          stops the centring watcher and deletes both .vbs files
#>
param(
    [Parameter(Position = 0)]
    [string]$Action,
    [Parameter(Position = 1)]
    [string]$Target,
    [Parameter(Position = 2)]
    [string]$GameDir,
    [string]$Game,
    [string]$PinnedGame,
    [string]$ConfigFile,
    [string]$GeneratedDir,
    [string[]]$SearchRoots,
    [ValidateSet('install', 'start')]
    [string]$DefaultAction = 'install'
)

$ErrorActionPreference = 'Stop'

$Here         = $PSScriptRoot
. (Join-Path $Here 'GameAliases.ps1')
$CenterScript = Join-Path $Here 'Center-Game.ps1'
$LaunchScript = Join-Path $Here 'Launch-Game.ps1'
$PinScript    = Join-Path $Here 'GameStartupPin.ps1'
if (-not $ConfigFile) { $ConfigFile = Get-GamesConfigFile }
$ExampleFile  = Get-GamesExampleFile
if (-not $GeneratedDir) { $GeneratedDir = Get-GeneratedGamesDir }
$AliasFile    = Get-ProgramAliasFile -GeneratedDir $GeneratedDir
$PinnedFile   = Get-PinnedGamesFile -GeneratedDir $GeneratedDir

function Test-PathLike([string]$value) {
    return ($value -match '[\\/:]') -or (Test-Path -LiteralPath $value)
}

function Show-MissingConfigHint {
    Write-Host "No config file found: $ConfigFile"
    Write-Host "Copy $ExampleFile to $ConfigFile and add your games (alias = exe)."
}

function Show-AliasList($aliases) {
    if (-not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
        Show-MissingConfigHint
        return
    }
    if ($aliases.Count -eq 0) {
        Write-Host "No aliases defined in $ConfigFile"
        return
    }
    foreach ($key in ($aliases.Keys | Sort-Object)) {
        $p = $aliases[$key]
        $fullExe = if ($p.exe -and $p.gameDir) { Join-Path $p.gameDir $p.exe } elseif ($p.exe) { $p.exe } else { $p.gameDir }
        $state = if ($p.exe -and $p.gameDir -and (Test-Path -LiteralPath $fullExe)) { 'found' }
                 elseif ($p.gameDir -and (Test-Path -LiteralPath $p.gameDir)) { 'dir found, exe missing' }
                 else { 'missing' }
        Write-Host ("{0,-12} {1} [{2}]" -f $key, $fullExe, $state)
    }
}

$ActionKey = if ($Action) { $Action.Trim().ToLowerInvariant() } else { '' }

if ($ActionKey -eq 'check') {
    $checkArgs = @('-NoProfile', '-ExecutionPolicy', 'RemoteSigned', '-File', $PinScript, '-Action', 'check')
    if ($Target) { $checkArgs += $Target }
    if ($GameDir) { $checkArgs += $GameDir }
    & powershell.exe @checkArgs
    exit $LASTEXITCODE
}

if ($ActionKey -eq 'pin') {
    $pinAction = if ($Target) { $Target } else { 'install' }
    $pinArgs = @('-NoProfile', '-ExecutionPolicy', 'RemoteSigned', '-File', $PinScript, '-Action', $pinAction)
    if ($GameDir) { $pinArgs += $GameDir }
    & powershell.exe @pinArgs
    exit $LASTEXITCODE
}

if ($ActionKey -eq 'sync') {
    if (-not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
        Show-MissingConfigHint
        exit 1
    }
    $null = Sync-GameConfig -ConfigFile $ConfigFile -GeneratedDir $GeneratedDir -Force
    $Aliases = Read-ProgramAliases -AliasFile $AliasFile -GeneratedDir $GeneratedDir -NoSync
    Write-Host "Generated $AliasFile"
    Write-Host "Generated $PinnedFile"
    Show-AliasList $Aliases
    exit 0
}

$null = Sync-GameConfig -ConfigFile $ConfigFile -GeneratedDir $GeneratedDir
$Aliases = Read-ProgramAliases -AliasFile $AliasFile -GeneratedDir $GeneratedDir -NoSync
$ValidActions = @('install', 'remove', 'status', 'start', 'launch', 'stop', 'close', 'kill', 'list', 'check', 'pin', 'sync')
$AliasList = ($Aliases.Keys | Sort-Object) -join ', '
$CustomGameDir = $false

if (-not $Action -and -not $Game) {
    if ($DefaultAction -eq 'start') {
        Write-Host 'Usage: game.cmd <alias> [gameDir]'
        Write-Host '       game.cmd <list|sync|check|pin|install|status|remove|start|stop|close|kill> [arg] [gameDir]'
        if (Test-Path -LiteralPath $ConfigFile -PathType Leaf) {
            Write-Host "Aliases ($ConfigFile):"
        }
        Show-AliasList $Aliases
        exit 2
    }
    $Action = $DefaultAction
}

$ActionKey = if ($Action) { $Action.Trim().ToLowerInvariant() } else { $DefaultAction }

if ($ActionKey -eq 'list') {
    Show-AliasList $Aliases
    exit 0
}

function Test-AccessDeniedError($errRecord) {
    if (-not $errRecord -or -not $errRecord.Exception) { return $false }
    $ex = $errRecord.Exception
    while ($ex) {
        if ($ex -is [ComponentModel.Win32Exception] -and $ex.NativeErrorCode -eq 5) { return $true }
        if ($ex.Message -match '(?i)access is denied') { return $true }
        $ex = $ex.InnerException
    }
    return $false
}

function Stop-TargetProcesses {
    param(
        [string]$Label,
        [Diagnostics.Process[]]$Processes,
        [switch]$Force
    )
    if (-not $Processes -or -not $Processes.Count) {
        Write-Host "$Label is not running."
        return 0
    }

    $targetIds = @($Processes | ForEach-Object { $_.Id } | Select-Object -Unique)
    $remaining = @($Processes)
    $denied = [Collections.Generic.List[int]]::new()

    if (-not $Force) {
        foreach ($p in $remaining) {
            try {
                if ($p.MainWindowHandle -ne 0) {
                    $null = $p.CloseMainWindow()
                }
            } catch {
                if (Test-AccessDeniedError $_) { [void]$denied.Add($p.Id) }
            }
        }
        $deadline = (Get-Date).AddSeconds(3)
        while ((Get-Date) -lt $deadline) {
            $still = @($targetIds | ForEach-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue } | Where-Object { $_ })
            if (-not $still.Count) {
                Write-Host "Closed $Label (pid $($targetIds -join ', '))."
                return 0
            }
            Start-Sleep -Milliseconds 200
        }
        $remaining = @($targetIds | ForEach-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue } | Where-Object { $_ })
    }

    $needElevation = [Collections.Generic.List[int]]::new()
    foreach ($p in $remaining) {
        try {
            Stop-Process -Id $p.Id -Force -ErrorAction Stop
        } catch {
            if (Test-AccessDeniedError $_) {
                [void]$needElevation.Add($p.Id)
            } else {
                $stillUp = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
                if ($stillUp) {
                    Write-Host "Failed to stop $Label pid $($p.Id): $($_.Exception.Message)"
                    return 1
                }
            }
        }
    }

    foreach ($id in $denied) {
        if (-not $needElevation.Contains($id) -and (Get-Process -Id $id -ErrorAction SilentlyContinue)) {
            [void]$needElevation.Add($id)
        }
    }

    if ($needElevation.Count -gt 0) {
        $idList = ($needElevation | Select-Object -Unique) -join ','
        Write-Host "$Label (pid $idList) is running elevated; requesting administrator approval to close it."
        $cmd = "Stop-Process -Id $idList -Force -ErrorAction SilentlyContinue"
        try {
            $elev = Start-Process -FilePath "$PSHOME\powershell.exe" `
                -ArgumentList "-NoProfile -ExecutionPolicy RemoteSigned -NonInteractive -Command `"$cmd`"" `
                -WorkingDirectory $PSHOME -Verb RunAs -WindowStyle Hidden -Wait -PassThru
            if ($elev.ExitCode -ne 0) {
                Write-Host "Elevated stop failed (exit $($elev.ExitCode))."
                return 1
            }
        } catch [ComponentModel.Win32Exception] {
            if ($_.Exception.NativeErrorCode -eq 1223) {
                Write-Host 'Administrator approval was canceled.'
                return 1
            }
            throw
        }
    }

    Start-Sleep -Milliseconds 300
    $left = @($targetIds | ForEach-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue } | Where-Object { $_ })
    if ($left.Count -gt 0) {
        Write-Host "Could not close $Label; still running pid(s): $(($left.Id) -join ', ')."
        return 1
    }

    $verb = if ($Force) { 'Force-stopped' } else { 'Closed' }
    Write-Host "$verb $Label (pid $($targetIds -join ', '))."
    return 0
}

function Get-AliasProcesses($profile) {
    $names = @($profile.processName, $profile.launcherProcess) |
        Where-Object { $_ } |
        Select-Object -Unique
    if (-not $names.Count) { return @() }
    $seen = @{}
    $procs = [Collections.Generic.List[Diagnostics.Process]]::new()
    foreach ($n in $names) {
        foreach ($p in @(Get-Process -Name $n -ErrorAction SilentlyContinue)) {
            if (-not $seen.ContainsKey($p.Id)) {
                $seen[$p.Id] = $true
                [void]$procs.Add($p)
            }
        }
    }
    return @($procs)
}

if ($ActionKey -in 'stop', 'close', 'kill' -and -not $Game -and -not $Target) {
    # 1) Search configured aliases from games.txt first.
    $runningAliases = @()
    foreach ($k in ($Aliases.Keys | Sort-Object)) {
        if (@(Get-AliasProcesses $Aliases[$k]).Count -gt 0) {
            $runningAliases += $k
        }
    }
    if ($runningAliases.Count -gt 1) {
        Write-Host "Multiple configured games are running: $($runningAliases -join ', ')"
        Write-Host "Specify which one to close: game.cmd $ActionKey <alias>"
        exit 1
    }
    if ($runningAliases.Count -eq 1) {
        $aliasKey = $runningAliases[0]
        $aliasProfile = $Aliases[$aliasKey]
        $label = "$($aliasProfile.displayName) ($aliasKey)"
        exit (Stop-TargetProcesses -Label $label -Processes (Get-AliasProcesses $aliasProfile) -Force:($ActionKey -eq 'kill'))
    }

    # 2) Fall back to scanning running processes inside common game folders.
    $commonMatches = @(Find-RunningCommonGames -SearchRoots $SearchRoots)
    if ($commonMatches.Count -eq 0) {
        Write-Host 'No running games found in config or common game folders.'
        exit 0
    }
    if ($commonMatches.Count -gt 1) {
        Write-Host 'Multiple games are running in common game folders:'
        foreach ($m in $commonMatches) {
            $pids = ($m.processes | ForEach-Object { $_.Id }) -join ', '
            Write-Host "  $($m.processName) -- $($m.path) (pid $pids)"
        }
        Write-Host "Add an alias in $ConfigFile and run: game.cmd $ActionKey <alias>"
        exit 1
    }
    $hit = $commonMatches[0]
    $label = "$($hit.displayName) ($($hit.processName))"
    Write-Host "Found running game in common folder: $($hit.path)"
    exit (Stop-TargetProcesses -Label $label -Processes $hit.processes -Force:($ActionKey -eq 'kill'))
}

if (-not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
    Show-MissingConfigHint
    exit 1
}

if ($Game) {
    $GameKey = $Game.Trim().ToLowerInvariant()
} elseif ($ActionKey -in $ValidActions) {
    if ($Target -and $Aliases.ContainsKey($Target.Trim().ToLowerInvariant())) {
        $GameKey = $Target.Trim().ToLowerInvariant()
    } elseif ($Aliases.ContainsKey('gtave')) { $GameKey = 'gtave' }
    elseif ($Aliases.Count -eq 1) { $GameKey = @($Aliases.Keys)[0] }
    else { throw "Specify a game alias. Valid aliases: $AliasList." }
} elseif ($Aliases.ContainsKey($ActionKey)) {
    # Allow: game.cmd gtav ["D:\Custom\Dir"]
    if ($Target -and -not $GameDir) { $GameDir = $Target; $Target = $null }
    $GameKey = $ActionKey
    $ActionKey = $DefaultAction
} else {
    throw "Unknown alias or action '$Action'. Valid aliases: $AliasList. Edit $ConfigFile to add more."
}

if ($ActionKey -notin $ValidActions) {
    throw "Unknown action '$Action'. Valid actions: $($ValidActions -join ', ')."
}

if ($Target) {
    $TargetKey = $Target.Trim().ToLowerInvariant()
    if ($Aliases.ContainsKey($TargetKey)) {
        $GameKey = $TargetKey
    } elseif (-not $GameDir -and (Test-PathLike $Target)) {
        $GameDir = $Target
    } else {
        throw "Unknown alias '$Target'. Valid aliases: $AliasList. Or pass a full folder path."
    }
}

if (-not $Aliases.ContainsKey($GameKey)) {
    throw "Unknown alias '$GameKey'. Valid aliases: $AliasList. Edit $ConfigFile to add more."
}

$Profile = $Aliases[$GameKey]
if ($GameDir) {
    $CustomGameDir = $true
    $resolvedExe = Find-GameExecutable -gameDir $GameDir
    $LauncherFile = if ($Profile.launcher -and (Test-Path -LiteralPath (Join-Path $GameDir $Profile.launcher))) { $Profile.launcher }
                    elseif ($resolvedExe) { $resolvedExe }
                    else { $Profile.launcher }
    $DetectedExe = if ($Profile.exe -and (Test-Path -LiteralPath (Join-Path $GameDir $Profile.exe))) { $Profile.exe }
                   elseif ($resolvedExe) { $resolvedExe }
                   else { $Profile.exe }
} else {
    $GameDir = $Profile.gameDir
    $LauncherFile = $Profile.launcher
    $DetectedExe = $Profile.exe
}
if (-not $PinnedGame) {
    $PinnedGame = if ($DetectedExe) { [IO.Path]::GetFileName($DetectedExe) } else { '' }
}

$DisplayName  = $Profile.displayName
$LauncherExe  = if ($LauncherFile -and $GameDir) { Join-Path $GameDir $LauncherFile } elseif ($LauncherFile) { $LauncherFile } else { $GameDir }
$StartupDir   = [Environment]::GetFolderPath('Startup')
$DesktopDir   = [Environment]::GetFolderPath('Desktop')
$CenterVbs    = Join-Path $StartupDir $Profile.centerAutostartVbs
$DesktopVbs   = Join-Path $DesktopDir $Profile.desktopLauncherVbs
$CenterLog    = Join-Path $env:LOCALAPPDATA (Join-Path $Profile.logSubdir 'center.log')

function Write-VbsLauncher {
    param(
        [string]$Path,
        [string[]]$Comments,
        [string]$Script,
        [string]$ScriptArgs = ''
    )
    $cmd = 'powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File ""{0}""' -f $Script
    if ($ScriptArgs) { $cmd += ' ' + $ScriptArgs }
    $lines = @()
    foreach ($c in $Comments) { $lines += "' $c" }
    $lines += 'Set sh = CreateObject("WScript.Shell")'
    $lines += ('sh.Run "{0}", 0, False' -f $cmd)
    Set-Content -LiteralPath $Path -Value $lines -Encoding ASCII
}

function Get-CenterWatchers {
    $escapedKey = [regex]::Escape($GameKey)
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object {
        if ($_.ProcessId -eq $PID -or -not $_.CommandLine -or $_.CommandLine -notmatch 'Center-(?:Game|GTAV)\.ps1') { return $false }
        if ($_.CommandLine -match "(?i)-Game\s+`"?$escapedKey`"?(?:\s|$)") { return $true }
        # Legacy gtave autostart watchers did not pass -Game.
        if ($GameKey -eq 'gtave' -and $_.CommandLine -notmatch '(?i)-Game\s+') { return $true }
        return $false
    }
}

function Stop-CenterWatcher {
    $stopped = @()
    foreach ($w in @(Get-CenterWatchers)) {
        try {
            Stop-Process -Id $w.ProcessId -Force -ErrorAction Stop
            $stopped += $w.ProcessId
        } catch { }
    }
    return $stopped
}

function Get-PinnedRuleState {
    if (-not $PinnedGame) { return 'none' }
    if (Test-StartupPinBlocked $PinnedGame) { return 'blocked' }
    if (-not (Test-Path -LiteralPath $PinnedFile -PathType Leaf)) { return 'none' }
    $lines = @(Get-Content -LiteralPath $PinnedFile -ErrorAction SilentlyContinue |
        ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ -and -not $_.StartsWith('#') })
    $exeLower = $PinnedGame.ToLowerInvariant()
    $fullLower = if ($DetectedExe -and $GameDir) { (Join-Path $GameDir $DetectedExe).ToLowerInvariant() } else { '' }
    if (($lines -contains "!$exeLower") -or ($fullLower -and ($lines -contains "!$fullLower")) -or ($lines -contains "!$GameKey")) { return 'excluded' }
    if (($lines -contains $exeLower) -or ($fullLower -and ($lines -contains $fullLower)) -or ($lines -contains $GameKey)) { return 'included' }
    return 'none'
}

function Invoke-Install {
    foreach ($f in $CenterScript, $LaunchScript, $PinScript, $ConfigFile) {
        if (-not (Test-Path -LiteralPath $f)) { Write-Host "Missing file: $f"; return 1 }
    }
    if (-not $GameDir -or -not $LauncherFile -or -not (Test-Path -LiteralPath $LauncherExe)) {
        Write-Host "$DisplayName ($GameKey) not found: $LauncherExe"
        Write-Host "Pass the install folder if it is somewhere else: game.cmd install $GameKey `"D:\path\to\game`""
        return 1
    }

    # 1) regenerate derived files and install startup-pin watcher if this game opts in
    $null = Sync-GameConfig -ConfigFile $ConfigFile -GeneratedDir $GeneratedDir -Force
    $pinState = Get-PinnedRuleState
    if ($pinState -eq 'included') {
        & powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $PinScript -Action install
        if ($LASTEXITCODE -ne 0) { Write-Host 'Installing the startup-pin watcher failed.'; return 1 }
    } else {
        Write-Host "Startup pin skipped for $GameKey ($pinState). Prefix with + in $ConfigFile only if this game hangs on startup."
    }

    # 2) centring watcher at logon + desktop launcher
    $old = @(Stop-CenterWatcher)
    if ($old.Count -gt 0) {
        Write-Host ("Stopped old centring watcher pid(s): " + ($old -join ', '))
        Start-Sleep -Milliseconds 300
    }

    $centerArgs = "-Game $GameKey -Forever"
    $launchArgs = "-Game $GameKey"
    if ($CustomGameDir) {
        $centerArgs = "-Game $GameKey -GameExe `"`"$LauncherExe`"`" -Forever"
        $launchArgs = "-Game $GameKey -GameDir `"`"$GameDir`"`""
    }

    Write-VbsLauncher -Path $CenterVbs -Script $CenterScript -ScriptArgs $centerArgs -Comments @(
        "Logon autostart: keeps the $DisplayName ($GameKey) window centred on the primary monitor.",
        "Installed by game.cmd. Run `"game.cmd remove $GameKey`" or delete this file to disable."
    )
    Write-VbsLauncher -Path $DesktopVbs -Script $LaunchScript -ScriptArgs $launchArgs -Comments @(
        "Starts $DisplayName ($GameKey) reliably: state snapshot, single-CPU pin while starting, release after the window appears.",
        'Installed by game.cmd. The centring watcher runs at logon.'
    )

    Start-Process -FilePath 'wscript.exe' -ArgumentList ('"{0}"' -f $CenterVbs)

    $watcher = $null
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 200
        $watcher = @(Get-CenterWatchers) | Select-Object -First 1
        if ($watcher) { break }
    }
    if (-not $watcher) {
        Write-Host "Centring watcher did not start. Check $CenterLog"
        return 1
    }

    Write-Host ("Game: $DisplayName ($GameKey)")
    Write-Host ("Centring watcher: running (pid {0})" -f $watcher.ProcessId)
    Write-Host ("Autostart: $CenterVbs")
    Write-Host ("Desktop launcher: $DesktopVbs")
    return 0
}

function Invoke-Remove {
    $old = @(Stop-CenterWatcher)
    if ($old.Count -gt 0) { Write-Host ("Stopped centring watcher pid(s) for ${GameKey}: " + ($old -join ', ')) }
    else { Write-Host "Centring watcher for $GameKey was not running." }

    foreach ($f in $CenterVbs, $DesktopVbs) {
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; Write-Host "Removed $f" }
        else { Write-Host "Not present: $f" }
    }
    Write-Host 'The startup-pin watcher is managed separately; run "game.cmd pin remove" to remove it too.'
    return 0
}

function Invoke-Status {
    Write-Host ("Alias: $GameKey ($DisplayName)")
    Write-Host ("Config: $ConfigFile")
    Write-Host ("Game: $LauncherExe (" + $(if ($GameDir -and $LauncherFile -and (Test-Path -LiteralPath $LauncherExe)) { 'found' } else { 'missing' }) + ")")
    Write-Host ("Autostart: " + $(if (Test-Path -LiteralPath $CenterVbs) { $CenterVbs } else { 'not installed' }))
    Write-Host ("Desktop launcher: " + $(if (Test-Path -LiteralPath $DesktopVbs) { $DesktopVbs } else { 'not installed' }))

    $w = @(Get-CenterWatchers)
    if ($w.Count -gt 0) { Write-Host ("Centring watcher: running (pid " + (($w | ForEach-Object { $_.ProcessId }) -join ', ') + ")") }
    else { Write-Host 'Centring watcher: not running' }

    switch (Get-PinnedRuleState) {
        'included' { Write-Host "Startup pin: $PinnedGame ($GameKey) is pinned (from $ConfigFile)" }
        'excluded' { Write-Host "Startup pin: $PinnedGame ($GameKey) is excluded (! prefix in $ConfigFile)" }
        'blocked'  { Write-Host "Startup pin: $PinnedGame ($GameKey) is skipped (startup pin breaks this game)" }
        default    {
            if ($PinnedGame) { Write-Host "Startup pin: $PinnedGame ($GameKey) is not pinned (opt in with +$GameKey = ... in $ConfigFile)" }
            else { Write-Host "Startup pin: executable not detected yet for $GameKey" }
        }
    }
    return 0
}

function Invoke-Start {
    if (-not (Test-Path -LiteralPath $LaunchScript)) { Write-Host "Missing file: $LaunchScript"; return 1 }
    if (-not $GameDir -or -not $LauncherFile -or -not (Test-Path -LiteralPath $LauncherExe)) {
        Write-Host "$DisplayName ($GameKey) not found: $LauncherExe"
        Write-Host "Pass the install folder if it is somewhere else: game.cmd $GameKey `"D:\path\to\game`""
        return 1
    }
    $psArgs = @('-NoProfile', '-ExecutionPolicy', 'RemoteSigned', '-File', $LaunchScript, '-Game', $GameKey)
    if ($CustomGameDir) { $psArgs += @('-GameDir', $GameDir) }
    Write-Host "Starting $DisplayName ($GameKey) from $LauncherExe"
    & powershell.exe @psArgs
    return $LASTEXITCODE
}

function Invoke-Stop([switch]$Force) {
    $procs = @(Get-AliasProcesses $Profile)
    return (Stop-TargetProcesses -Label "$DisplayName ($GameKey)" -Processes $procs -Force:$Force)
}

switch ($ActionKey) {
    'install' { exit (Invoke-Install) }
    'remove'  { exit (Invoke-Remove) }
    'status'  { exit (Invoke-Status) }
    'start'   { exit (Invoke-Start) }
    'launch'  { exit (Invoke-Start) }
    'stop'    { exit (Invoke-Stop) }
    'close'   { exit (Invoke-Stop) }
    'kill'    { exit (Invoke-Stop -Force) }
}
