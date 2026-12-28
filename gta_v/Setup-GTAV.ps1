#requires -Version 5.1
<#
.SYNOPSIS
Installs the GTA V / GTA V Enhanced centred-launch setup on this machine.

.DESCRIPTION
Accepts program aliases defined in game_startup_pin\program_aliases.json
(for example: gtav for Grand Theft Auto V, gtave for Grand Theft Auto V Enhanced).
Defaults to gtave.

install (default):
  1. adds the game exe to game_startup_pin\pinned_games.txt if missing and installs the
     generic GameStartupPin watcher (pins the game to one CPU while it starts)
  2. writes the Startup centring autostart .vbs (Center-GTAV.ps1 -Game <alias> -Forever)
  3. writes the Desktop centred launcher .vbs (Launch-GTAV.ps1 -Game <alias>)
  4. restarts the centring watcher

remove: stops the centring watcher and deletes both .vbs files (the startup-pin
watcher is managed by game_startup_pin.cmd).
status: shows what is installed and running.
start (or launch): snapshots state and starts the game using Launch-GTAV.ps1.

Use gta_v_setup.cmd as the entry point.
#>
param(
    [Parameter(Position = 0)]
    [string]$Action = 'install',
    [Parameter(Position = 1)]
    [string]$Target,
    [Parameter(Position = 2)]
    [string]$GameDir,
    [string]$Game,
    [string]$PinnedGame
)

$ErrorActionPreference = 'Stop'

$Here         = $PSScriptRoot
$RepoRoot     = Split-Path $Here -Parent
$CenterScript = Join-Path $Here 'Center-GTAV.ps1'
$LaunchScript = Join-Path $Here 'Launch-GTAV.ps1'
$PinScript    = Join-Path $RepoRoot 'game_startup_pin.cmd'
$ConfigFile   = Join-Path $RepoRoot 'game_startup_pin\pinned_games.txt'
$AliasFile    = Join-Path $RepoRoot 'game_startup_pin\program_aliases.json'

function Read-Aliases {
    if (-not (Test-Path -LiteralPath $AliasFile)) { throw "Missing alias file: $AliasFile" }
    $raw = Get-Content -LiteralPath $AliasFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $map = @{}
    foreach ($prop in $raw.PSObject.Properties) {
        $map[$prop.Name.ToLowerInvariant()] = $prop.Value
    }
    return $map
}

function Test-PathLike([string]$value) {
    return ($value -match '[\\/:]') -or (Test-Path -LiteralPath $value)
}

$Aliases = Read-Aliases
$ValidActions = @('install', 'remove', 'status', 'start', 'launch')
$AliasList = ($Aliases.Keys | Sort-Object) -join ', '
$ActionKey = $Action.Trim().ToLowerInvariant()
$CustomGameDir = $false

if ($Game) {
    $GameKey = $Game.Trim().ToLowerInvariant()
} elseif ($ActionKey -in $ValidActions) {
    $GameKey = 'gtave'
} elseif ($Aliases.ContainsKey($ActionKey)) {
    # Allow: gta_v_setup.cmd gtav ["D:\Custom\Dir"]
    if ($Target -and -not $GameDir) { $GameDir = $Target; $Target = $null }
    $GameKey = $ActionKey
    $ActionKey = 'install'
} else {
    throw "Unknown action or alias '$Action'. Valid actions: $($ValidActions -join ', '). Valid aliases: $AliasList."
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
    throw "Unknown alias '$GameKey'. Valid aliases: $AliasList."
}

$Profile = $Aliases[$GameKey]
if ($GameDir) {
    $CustomGameDir = $true
} else {
    $GameDir = $Profile.gameDir
}
if (-not $PinnedGame) {
    $PinnedGame = $Profile.exe
}

$DisplayName  = $Profile.displayName
$LauncherExe  = Join-Path $GameDir $Profile.launcher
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
        if ($_.ProcessId -eq $PID -or -not $_.CommandLine -or $_.CommandLine -notmatch 'Center-GTAV\.ps1') { return $false }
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
    $patterns = @(Get-Content -LiteralPath $ConfigFile -ErrorAction SilentlyContinue |
        ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ -and -not $_.StartsWith('#') })
    return ($patterns -contains $PinnedGame.ToLowerInvariant()) -or ($patterns -contains $GameKey)
}

function Invoke-Install {
    foreach ($f in $CenterScript, $LaunchScript, $PinScript, $ConfigFile) {
        if (-not (Test-Path -LiteralPath $f)) { Write-Host "Missing file: $f"; return 1 }
    }
    if (-not (Test-Path -LiteralPath $LauncherExe)) {
        Write-Host "$DisplayName ($GameKey) not found: $LauncherExe"
        Write-Host "Pass the install folder if it is somewhere else: gta_v_setup.cmd install $GameKey `"D:\path\to\game`""
        return 1
    }

    # 1) startup-pin watcher: make sure the game exe (or alias) is on the watch list
    if (-not (Test-PinnedRulePresent)) {
        Add-Content -LiteralPath $ConfigFile -Value $PinnedGame -Encoding ASCII
        Write-Host "Added $PinnedGame to game_startup_pin\pinned_games.txt"
    }
    & $PinScript install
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
        "Installed by gta_v_setup.cmd. Run `"gta_v_setup.cmd remove $GameKey`" or delete this file to disable."
    )
    Write-VbsLauncher -Path $DesktopVbs -Script $LaunchScript -ScriptArgs $launchArgs -Comments @(
        "Starts $DisplayName ($GameKey) reliably: state snapshot, single-CPU pin while starting, release after the window appears.",
        'Installed by gta_v_setup.cmd. The centring watcher runs at logon.'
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
    Write-Host 'The startup-pin watcher is managed separately; run "game_startup_pin.cmd remove" to remove it too.'
    return 0
}

function Invoke-Status {
    Write-Host ("Alias: $GameKey ($DisplayName)")
    Write-Host ("Game: $LauncherExe (" + $(if (Test-Path -LiteralPath $LauncherExe) { 'found' } else { 'missing' }) + ")")
    Write-Host ("Autostart: " + $(if (Test-Path -LiteralPath $CenterVbs) { $CenterVbs } else { 'not installed' }))
    Write-Host ("Desktop launcher: " + $(if (Test-Path -LiteralPath $DesktopVbs) { $DesktopVbs } else { 'not installed' }))

    $w = @(Get-CenterWatchers)
    if ($w.Count -gt 0) { Write-Host ("Centring watcher: running (pid " + (($w | ForEach-Object { $_.ProcessId }) -join ', ') + ")") }
    else { Write-Host 'Centring watcher: not running' }

    if (Test-PinnedRulePresent) { Write-Host "Startup pin: $PinnedGame ($GameKey) is in game_startup_pin\pinned_games.txt" }
    else { Write-Host "Startup pin: $PinnedGame ($GameKey) is NOT in game_startup_pin\pinned_games.txt (run game_startup_pin.cmd)" }
    return 0
}

function Invoke-Start {
    if (-not (Test-Path -LiteralPath $LaunchScript)) { Write-Host "Missing file: $LaunchScript"; return 1 }
    if (-not (Test-Path -LiteralPath $LauncherExe)) {
        Write-Host "$DisplayName ($GameKey) not found: $LauncherExe"
        Write-Host "Pass the install folder if it is somewhere else: gta_v_setup.cmd start $GameKey `"D:\path\to\game`""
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
