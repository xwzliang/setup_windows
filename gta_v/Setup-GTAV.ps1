#requires -Version 5.1
<#
.SYNOPSIS
Installs the GTA V Enhanced centred-launch setup on this machine.

.DESCRIPTION
install (default):
  1. adds GTA5_Enhanced.exe to game_startup_pin\pinned_games.txt if missing and installs the
     generic GameStartupPin watcher (pins the game to CPU 0 while it starts)
  2. writes Startup\GTAV-Center-Autostart.vbs (Center-GTAV.ps1 -Forever)
  3. writes Desktop\GTA V (Centered).vbs (Launch-GTAV.ps1: snapshot + pin + launch)
  4. restarts the centring watcher

remove: stops the centring watcher and deletes both .vbs files (the startup-pin
watcher is managed by game_startup_pin.cmd).
status: shows what is installed and running.

Use gta_v_setup.cmd as the entry point.
#>
param(
    [ValidateSet('install', 'remove', 'status')]
    [string]$Action = 'install',
    [string]$GameDir = 'C:\Program Files (x86)\Grand Theft Auto V Enhanced',
    [string]$PinnedGame = 'GTA5_Enhanced.exe'
)

$ErrorActionPreference = 'Stop'

$Here         = $PSScriptRoot
$RepoRoot     = Split-Path $Here -Parent
$CenterScript = Join-Path $Here 'Center-GTAV.ps1'
$LaunchScript = Join-Path $Here 'Launch-GTAV.ps1'
$PinScript    = Join-Path $RepoRoot 'game_startup_pin.cmd'
$ConfigFile   = Join-Path $RepoRoot 'game_startup_pin\pinned_games.txt'
$StartupDir   = [Environment]::GetFolderPath('Startup')
$DesktopDir   = [Environment]::GetFolderPath('Desktop')
$CenterVbs    = Join-Path $StartupDir 'GTAV-Center-Autostart.vbs'
$DesktopVbs   = Join-Path $DesktopDir 'GTA V (Centered).vbs'
$GameExe      = Join-Path $GameDir 'PlayGTAV.exe'
$CenterLog    = Join-Path $env:LOCALAPPDATA 'GTAV_Tools\center.log'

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
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -match 'Center-GTAV\.ps1'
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

function Invoke-Install {
    foreach ($f in $CenterScript, $LaunchScript, $PinScript, $ConfigFile) {
        if (-not (Test-Path -LiteralPath $f)) { Write-Host "Missing file: $f"; return 1 }
    }
    if (-not (Test-Path -LiteralPath $GameExe)) {
        Write-Host "GTA V Enhanced not found: $GameExe"
        Write-Host 'Pass the install folder as the second argument if it is somewhere else: gta_v_setup.cmd install "D:\path\to\game"'
        return 1
    }

    # 1) startup-pin watcher: make sure the game exe is on the watch list
    $patterns = @(Get-Content -LiteralPath $ConfigFile -ErrorAction SilentlyContinue |
        ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
    if ($patterns -notcontains $PinnedGame) {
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

    Write-VbsLauncher -Path $CenterVbs -Script $CenterScript -ScriptArgs '-Forever' -Comments @(
        'Logon autostart: keeps the GTA V Enhanced window centred on the primary monitor.',
        'Installed by gta_v_setup.cmd. Run "gta_v_setup.cmd remove" or delete this file to disable.'
    )
    Write-VbsLauncher -Path $DesktopVbs -Script $LaunchScript -Comments @(
        'Starts GTA V Enhanced reliably: state snapshot, CPU 0 pin while starting, release after the window appears.',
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

    Write-Host ("Centring watcher: running (pid {0})" -f $watcher.ProcessId)
    Write-Host ("Autostart: $CenterVbs")
    Write-Host ("Desktop launcher: $DesktopVbs")
    return 0
}

function Invoke-Remove {
    $old = @(Stop-CenterWatcher)
    if ($old.Count -gt 0) { Write-Host ("Stopped centring watcher pid(s): " + ($old -join ', ')) }
    else { Write-Host 'Centring watcher was not running.' }

    foreach ($f in $CenterVbs, $DesktopVbs) {
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; Write-Host "Removed $f" }
        else { Write-Host "Not present: $f" }
    }
    Write-Host 'The startup-pin watcher is managed separately; run "game_startup_pin.cmd remove" to remove it too.'
    return 0
}

function Invoke-Status {
    Write-Host ("Game: $GameExe (" + $(if (Test-Path -LiteralPath $GameExe) { 'found' } else { 'missing' }) + ")")
    Write-Host ("Autostart: " + $(if (Test-Path -LiteralPath $CenterVbs) { $CenterVbs } else { 'not installed' }))
    Write-Host ("Desktop launcher: " + $(if (Test-Path -LiteralPath $DesktopVbs) { $DesktopVbs } else { 'not installed' }))

    $w = @(Get-CenterWatchers)
    if ($w.Count -gt 0) { Write-Host ("Centring watcher: running (pid " + (($w | ForEach-Object { $_.ProcessId }) -join ', ') + ")") }
    else { Write-Host 'Centring watcher: not running' }

    $patterns = @(Get-Content -LiteralPath $ConfigFile -ErrorAction SilentlyContinue |
        ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
    if ($patterns -contains $PinnedGame) { Write-Host "Startup pin: $PinnedGame is in game_startup_pin\pinned_games.txt" }
    else { Write-Host "Startup pin: $PinnedGame is NOT in game_startup_pin\pinned_games.txt (run game_startup_pin.cmd)" }
    return 0
}

switch ($Action) {
    'install' { exit (Invoke-Install) }
    'remove'  { exit (Invoke-Remove) }
    'status'  { exit (Invoke-Status) }
}
