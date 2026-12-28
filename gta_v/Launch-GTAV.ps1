#requires -Version 5.1
<#
.SYNOPSIS
Launches GTA V Enhanced reliably: snapshots state, starts the game, pins it to
CPU 0 while it initialises and releases the pin when the window appears.

.DESCRIPTION
Used by the desktop "GTA V (Centered).vbs" shortcut written by gta_v_setup.cmd.
The generic GameStartupPin watcher does the same pin for every launch path;
this launcher additionally snapshots settings/saves before each start, cleans
up a stuck leftover process, and shows a popup if the game still does not start.

Log: %LOCALAPPDATA%\GTAV_Tools\launch.log
Snapshots: %USERPROFILE%\GTAV_state_backups\auto\<timestamp>\ (keeps the last 5)
#>
param(
    [int]$WindowTimeoutSec = 90,
    [int]$PinReleaseDelaySec = 3,
    [int]$ReleaseWorkingSetMB = 1800,
    [int]$PostWindowMinPinSec = 10,
    [int]$PostWindowMaxPinSec = 90,
    [switch]$NoPopup,
    [switch]$SkipLaunch,
    [string]$GameDir = 'C:\Program Files (x86)\Grand Theft Auto V Enhanced'
)

$ErrorActionPreference = 'Continue'
$GameExe  = Join-Path $GameDir 'PlayGTAV.exe'
$LogFile  = Join-Path $env:LOCALAPPDATA 'GTAV_Tools\launch.log'
$BackupRoot = Join-Path $env:USERPROFILE 'GTAV_state_backups\auto'

function Log([string]$msg) {
    $dir = Split-Path $LogFile -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
    Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
}

function Test-StartupWatcher {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $config = Join-Path $repoRoot 'game_startup_pin\pinned_games.txt'
    try {
        $event = [Threading.EventWaitHandle]::OpenExisting('Local\GameStartupPin-' + $config.Replace('\','/').ToLowerInvariant())
        $event.Dispose()
        return $true
    } catch [Threading.WaitHandleCannotBeOpenedException] { return $false }
}

function Get-GameWindowProcess {
    Get-Process -Name 'GTA5_Enhanced' -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Refresh(); $_.MainWindowHandle -ne 0 } catch { $false }
    }
}

function Stop-Game {
    foreach ($n in 'GTA5_Enhanced', 'PlayGTAV') {
        Get-Process -Name $n -ErrorAction SilentlyContinue | ForEach-Object {
            $id = $_.Id
            try { Stop-Process -Id $id -Force -ErrorAction Stop; Log "killed $n pid=$id" }
            catch { Log "kill failed $n pid=$id : $($_.Exception.Message)" }
        }
    }
}

function Wait-GameWindow([int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 700
        $p = Get-GameWindowProcess
        if ($p) { return $p }
    }
    return $null
}

function Backup-State {
    try {
        if (-not (Test-Path $BackupRoot)) { New-Item -ItemType Directory -Path $BackupRoot -Force | Out-Null }
        $dst = Join-Path $BackupRoot (Get-Date -Format 'yyyyMMdd_HHmmss')
        New-Item -ItemType Directory -Path $dst -Force | Out-Null

        $docs = Join-Path $env:USERPROFILE 'Documents\Rockstar Games\GTAV Enhanced'
        $emu  = 'C:\Users\Public\Documents\Socialclub\RUNE\GTAV Enhanced\101001101010'

        if (Test-Path (Join-Path $docs 'settings.xml')) {
            Copy-Item -LiteralPath (Join-Path $docs 'settings.xml') -Destination (Join-Path $dst 'settings.xml') -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path (Join-Path $docs 'Profiles')) {
            Copy-Item -LiteralPath (Join-Path $docs 'Profiles') -Destination (Join-Path $dst 'Profiles') -Recurse -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path $emu) {
            Copy-Item -LiteralPath $emu -Destination (Join-Path $dst 'emu_101001101010') -Recurse -Force -ErrorAction SilentlyContinue
        }

        Get-ChildItem -LiteralPath $BackupRoot -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -Skip 5 |
            ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }

        Log "state snapshot saved to $dst"
    } catch {
        Log ('state snapshot failed: ' + $_.Exception.Message)
    }
}

Log '--- launcher start'

if (Get-GameWindowProcess) { Log 'game already running with a window -> nothing to do'; return }

$leftovers = Get-Process -Name 'GTA5_Enhanced', 'PlayGTAV' -ErrorAction SilentlyContinue
if ($leftovers) { Log 'stuck leftovers found -> cleaning'; Stop-Game; Start-Sleep -Milliseconds 800 }

if ($SkipLaunch) { Log 'SkipLaunch set -> done'; return }

Backup-State

try {
    Start-Process -FilePath $GameExe -WorkingDirectory $GameDir
    Log 'started PlayGTAV.exe'
} catch {
    Log ('start failed: ' + $_.Exception.Message)
}

# Let the installed watcher own affinity and respect its exclusions. Only
# use the launcher's backup pin if the watcher is absent.
$managed = Test-StartupWatcher
$pinned = $false
$pinDeadline = (Get-Date).AddSeconds(30)
while (!$managed -and (Get-Date) -lt $pinDeadline) {
    $g = Get-Process -Name 'GTA5_Enhanced' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($g) {
        try {
            $original = $g.ProcessorAffinity
            $bits = $original.ToInt64()
            $single = [IntPtr]($bits -band (-$bits))
            if (!$bits -or $single -eq $original) { break }
            $g.ProcessorAffinity = $single
            $pinned = $true
            Log "backup pin on GTA5_Enhanced pid=$($g.Id) mask=$single"
        } catch {
            Log ('backup pin failed: ' + $_.Exception.Message)
        }
        break
    }
    Start-Sleep -Milliseconds 60
}
if ($managed) { Log 'startup watcher managing affinity' }

$p = Wait-GameWindow $WindowTimeoutSec
if ($p) {
    if (!$pinned -or $p.Id -ne $g.Id) { Log "OK: window appeared (pid=$($p.Id))"; return }
    # Keep the pin through D3D12 init and loading: releasing right after the
    # window appears can hit the same deadlock during D3D12 setup. Release once
    # the working set shows the game is loaded (or after the maximum wait).
    Log "window appeared (pid=$($p.Id)) -> holding pin until loaded (WS >= $ReleaseWorkingSetMB MB, max $PostWindowMaxPinSec s)"
    $windowSeen = Get-Date
    $releaseAt = $null
    while ($true) {
        Start-Sleep -Milliseconds 500
        try { $p.Refresh(); if ($p.HasExited) { break } } catch { break }
        $ws = [int64]$p.WorkingSet64
        $since = ((Get-Date) - $windowSeen).TotalSeconds
        if (-not $releaseAt) {
            if ($since -ge $PostWindowMinPinSec -and $ReleaseWorkingSetMB -gt 0 -and $ws -ge ([int64]$ReleaseWorkingSetMB * 1MB)) { $releaseAt = Get-Date }
            elseif ($since -ge $PostWindowMaxPinSec) { $releaseAt = Get-Date }
        }
        if ($releaseAt -and ((Get-Date) - $releaseAt).TotalSeconds -ge $PinReleaseDelaySec) { break }
    }
    try {
        $p.Refresh()
        if (!$p.HasExited -and $p.ProcessorAffinity -eq $single) {
            $p.ProcessorAffinity = $original
            Log "restored mask $original on pid=$($p.Id)"
        }
    } catch { Log ('affinity release failed: ' + $_.Exception.Message) }
    Log "OK: window appeared (pid=$($p.Id))"
    return
}

Log "HANG: no window after $WindowTimeoutSec s -> killing stuck process"
Stop-Game

if (-not $NoPopup) {
    try {
        $msg = "GTA V did not start.`n`n" +
               "Run game_startup_pin.cmd status to check the startup-pin watcher,`n" +
               "or restart Windows once and try again.`n`n" +
               "Your settings and saves are kept in $BackupRoot"
        $sh = New-Object -ComObject WScript.Shell
        $sh.Popup($msg, 30, 'GTA V', 48) | Out-Null
    } catch { }
}
