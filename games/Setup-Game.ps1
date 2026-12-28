#requires -Version 5.1
<#
.SYNOPSIS
Manages and starts games configured in game_startup_pin\program_aliases.json.

.DESCRIPTION
Use game.cmd (default action: start).

Aliases can be a simple folder name under C:\Games, a full path to a folder or
.exe, or an object with custom overrides (like gtav and gtave).

Actions:
  start / launch  snapshots state (when configured) and launches via Launch-Game.ps1
  list            lists configured aliases, resolved paths, and whether found
  check           previews the startup-pin matching rule (forwards to GameStartupPin.ps1)
  pin             manages the global startup-pin watcher [install|status|remove|check|watch]
  watch           runs the global startup-pin watcher loop (used by logon autostart)
  install         adds the game rule to pinned_games.txt, installs the startup-pin
                  watcher, writes the Startup centring autostart and Desktop launcher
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
    [ValidateSet('install', 'start')]
    [string]$DefaultAction = 'install'
)

$ErrorActionPreference = 'Stop'

$Here         = $PSScriptRoot
$RepoRoot     = Split-Path $Here -Parent
. (Join-Path $RepoRoot 'game_startup_pin\GameAliases.ps1')
$CenterScript = Join-Path $Here 'Center-Game.ps1'
$LaunchScript = Join-Path $Here 'Launch-Game.ps1'
$PinScript    = Join-Path $RepoRoot 'game_startup_pin\GameStartupPin.ps1'
$ConfigFile   = Join-Path $RepoRoot 'game_startup_pin\pinned_games.txt'
$AliasFile    = Get-ProgramAliasFile

function Test-PathLike([string]$value) {
    return ($value -match '[\\/:]') -or (Test-Path -LiteralPath $value)
}

function Show-AliasList($aliases) {
    if ($aliases.Count -eq 0) {
        Write-Host "No aliases defined in $AliasFile"
        return
    }
    foreach ($key in ($aliases.Keys | Sort-Object)) {
        $p = $aliases[$key]
        $fullExe = if ($p.exe -and $p.gameDir) { Join-Path $p.gameDir $p.exe } else { $p.gameDir }
        $state = if ($fullExe -and (Test-Path -LiteralPath $fullExe)) { 'found' }
                 elseif ($p.gameDir -and (Test-Path -LiteralPath $p.gameDir)) { 'dir found, exe missing' }
                 else { 'missing' }
        Write-Host ("{0,-12} {1} [{2}]" -f $key, $fullExe, $state)
    }
}

$Aliases = Read-ProgramAliases -AliasFile $AliasFile
$ValidActions = @('install', 'remove', 'status', 'start', 'launch', 'list', 'check', 'pin')
$AliasList = ($Aliases.Keys | Sort-Object) -join ', '
$CustomGameDir = $false

if (-not $Action -and -not $Game) {
    if ($DefaultAction -eq 'start') {
        Write-Host 'Usage: game.cmd <alias> [gameDir]'
        Write-Host '       game.cmd <list|check|pin|install|status|remove|start> [arg] [gameDir]'
        Write-Host "Aliases ($AliasFile):"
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

if ($Game) {
    $GameKey = $Game.Trim().ToLowerInvariant()
} elseif ($ActionKey -in $ValidActions) {
    $GameKey = 'gtave'
} elseif ($Aliases.ContainsKey($ActionKey)) {
    # Allow: game.cmd gtav ["D:\Custom\Dir"]
    if ($Target -and -not $GameDir) { $GameDir = $Target; $Target = $null }
    $GameKey = $ActionKey
    $ActionKey = $DefaultAction
} else {
    throw "Unknown alias or action '$Action'. Valid aliases: $AliasList. Add more in $AliasFile."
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
    throw "Unknown alias '$GameKey'. Valid aliases: $AliasList. Add more in $AliasFile."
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
$LauncherExe  = if ($LauncherFile -and $GameDir) { Join-Path $GameDir $LauncherFile } else { $GameDir }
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

function Test-PinnedRulePresent {
    if (-not $PinnedGame) { return $false }
    $patterns = @(Get-Content -LiteralPath $ConfigFile -ErrorAction SilentlyContinue |
        ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ -and -not $_.StartsWith('#') })
    return ($patterns -contains $PinnedGame.ToLowerInvariant()) -or ($patterns -contains $GameKey)
}

function Invoke-Install {
    foreach ($f in $CenterScript, $LaunchScript, $PinScript, $ConfigFile) {
        if (-not (Test-Path -LiteralPath $f)) { Write-Host "Missing file: $f"; return 1 }
    }
    if (-not $LauncherFile -or -not (Test-Path -LiteralPath $LauncherExe)) {
        Write-Host "$DisplayName ($GameKey) not found: $LauncherExe"
        Write-Host "Pass the install folder if it is somewhere else: game.cmd install $GameKey `"D:\path\to\game`""
        return 1
    }

    # 1) startup-pin watcher: make sure the game exe (or alias) is on the watch list
    if ($PinnedGame -and -not (Test-PinnedRulePresent)) {
        Add-Content -LiteralPath $ConfigFile -Value $PinnedGame -Encoding ASCII
        Write-Host "Added $PinnedGame to game_startup_pin\pinned_games.txt"
    }
    & powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $PinScript -Action install
    if ($LASTEXITCODE -ne 0) { Write-Host 'Installing the startup-pin watcher failed.'; return 1 }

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
    Write-Host ("Game: $LauncherExe (" + $(if ($LauncherFile -and (Test-Path -LiteralPath $LauncherExe)) { 'found' } else { 'missing' }) + ")")
    Write-Host ("Autostart: " + $(if (Test-Path -LiteralPath $CenterVbs) { $CenterVbs } else { 'not installed' }))
    Write-Host ("Desktop launcher: " + $(if (Test-Path -LiteralPath $DesktopVbs) { $DesktopVbs } else { 'not installed' }))

    $w = @(Get-CenterWatchers)
    if ($w.Count -gt 0) { Write-Host ("Centring watcher: running (pid " + (($w | ForEach-Object { $_.ProcessId }) -join ', ') + ")") }
    else { Write-Host 'Centring watcher: not running' }

    if ($PinnedGame -and (Test-PinnedRulePresent)) { Write-Host "Startup pin: $PinnedGame ($GameKey) is in game_startup_pin\pinned_games.txt" }
    elseif ($PinnedGame) { Write-Host "Startup pin: $PinnedGame ($GameKey) is NOT in game_startup_pin\pinned_games.txt (covered by @auto if in C:\Games)" }
    else { Write-Host "Startup pin: executable not detected yet for $GameKey" }
    return 0
}

function Invoke-Start {
    if (-not (Test-Path -LiteralPath $LaunchScript)) { Write-Host "Missing file: $LaunchScript"; return 1 }
    if (-not $LauncherFile -or -not (Test-Path -LiteralPath $LauncherExe)) {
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

switch ($ActionKey) {
    'install' { exit (Invoke-Install) }
    'remove'  { exit (Invoke-Remove) }
    'status'  { exit (Invoke-Status) }
    'start'   { exit (Invoke-Start) }
    'launch'  { exit (Invoke-Start) }
}
