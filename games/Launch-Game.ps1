#requires -Version 5.1
<#
.SYNOPSIS
Launches GTA V or GTA V Enhanced reliably: snapshots state, starts the game,
pins it to one CPU while it initialises and releases the pin when the window appears.

.DESCRIPTION
Accepts program aliases defined in games\games.txt
(auto-generated into games\generated\program_aliases.json). Defaults to gtave.

Used by game.cmd and the desktop launcher shortcut written by game.cmd.
The generic GameStartupPin watcher does the same pin for every launch path;
this launcher additionally snapshots settings/saves before each start, cleans
up a stuck leftover process, and shows a popup if the game still does not start.

Log: %LOCALAPPDATA%\GTAV_Tools\launch.log (gtave) or GTAV_Tools\gtav\launch.log (gtav)
Snapshots: %USERPROFILE%\GTAV_state_backups\... (keeps the last 5)
#>
param(
    [string]$Game = 'gtave',
    [int]$WindowTimeoutSec = 90,
    [int]$PinReleaseDelaySec = 3,
    [int]$ReleaseWorkingSetMB = 1800,
    [int]$PostWindowMinPinSec = 10,
    [int]$PlateauSec = 12,
    [int]$PostWindowMaxPinSec = 90,
    [switch]$NoPopup,
    [switch]$SkipLaunch,
    [string]$GameDir
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'GameAliases.ps1')
$Aliases = Read-ProgramAliases
$GameKey = $Game.Trim().ToLowerInvariant()
if (-not $Aliases.ContainsKey($GameKey)) {
    throw "Unknown alias '$Game'. Valid aliases: $(($Aliases.Keys | Sort-Object) -join ', ')."
}
$Profile         = $Aliases[$GameKey]
$DisplayName     = $Profile.displayName
if (-not $GameDir) { $GameDir = $Profile.gameDir }
$detectedExe     = if ($Profile.exe -and (Test-Path -LiteralPath (Join-Path $GameDir $Profile.exe))) { $Profile.exe } else { Find-GameExecutable -gameDir $GameDir }
$LauncherFile    = if ($Profile.launcher -and (Test-Path -LiteralPath (Join-Path $GameDir $Profile.launcher))) { $Profile.launcher } elseif ($detectedExe) { $detectedExe } else { $Profile.launcher }
$ProcessName     = if ($Profile.processName) { $Profile.processName } elseif ($detectedExe) { [IO.Path]::GetFileNameWithoutExtension($detectedExe) } else { '' }
$LauncherProcess = if ($LauncherFile) { [IO.Path]::GetFileNameWithoutExtension($LauncherFile) } else { $Profile.launcherProcess }
$GameExe         = if ($LauncherFile -and $GameDir) { Join-Path $GameDir $LauncherFile } else { $GameDir }
$LogFile         = Join-Path $env:LOCALAPPDATA (Join-Path $Profile.logSubdir 'launch.log')
$BackupRoot      = Join-Path $env:USERPROFILE $Profile.backupSubdir
$DocsDir         = if ($Profile.docsSubdir) { Join-Path $env:USERPROFILE (Join-Path 'Documents' $Profile.docsSubdir) } else { '' }
$EmuDir          = $Profile.emuDir
$CenterScript    = Join-Path $PSScriptRoot 'Center-Game.ps1'

function Center-GameWindow([int]$durationSec = 0) {
    if (-not (Test-Path -LiteralPath $CenterScript)) { return }
    $psArgs = @('-NoProfile', '-ExecutionPolicy', 'RemoteSigned', '-File', $CenterScript, '-Game', $GameKey)
    if ($durationSec -gt 0) { $psArgs += @('-DurationSec', [string]$durationSec) }
    else { $psArgs += '-Once' }
    try {
        & powershell.exe @psArgs | Out-Null
        Log "centered window (durationSec=$durationSec, exit=$LASTEXITCODE)"
    } catch {
        Log ('center failed: ' + $_.Exception.Message)
    }
}

function Log([string]$msg) {
    $dir = Split-Path $LogFile -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
    Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
}

function Test-StartupWatcher {
    $config = Get-GamesConfigFile
    try {
        $event = [Threading.EventWaitHandle]::OpenExisting('Local\GameStartupPin-' + $config.Replace('\','/').ToLowerInvariant())
        $event.Dispose()
        return $true
    } catch [Threading.WaitHandleCannotBeOpenedException] { return $false }
}

function Ensure-StartupWatcher {
    $autostart = Join-Path ([Environment]::GetFolderPath('Startup')) 'GameStartupPin-Autostart.vbs'
    $autostartOk = (Test-Path -LiteralPath $autostart) -and (Select-String -LiteralPath $autostart -SimpleMatch 'game.cmd' -Quiet)
    if ((Test-StartupWatcher) -and $autostartOk) { return $true }
    Log 'startup watcher not running or autostart missing/outdated -> installing'
    try {
        $pinScript = Join-Path $PSScriptRoot 'GameStartupPin.ps1'
        & powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $pinScript -Action install | Out-Null
        if ($LASTEXITCODE -eq 0 -and (Test-StartupWatcher)) {
            Log 'startup watcher installed and running'
            return $true
        }
        Log "startup watcher install failed (exit=$LASTEXITCODE); continuing with backup pin"
    } catch {
        Log ('startup watcher install error: ' + $_.Exception.Message + '; continuing with backup pin')
    }
    return $false
}

function Get-GameWindowProcess {
    Get-Process -Name $ProcessName -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Refresh(); $_.MainWindowHandle -ne 0 } catch { $false }
    }
}

function Stop-Game {
    foreach ($n in $ProcessName, $LauncherProcess) {
        if (-not $n) { continue }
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
    if (-not $DocsDir -and -not $EmuDir) { return }
    try {
        if (-not (Test-Path $BackupRoot)) { New-Item -ItemType Directory -Path $BackupRoot -Force | Out-Null }
        $dst = Join-Path $BackupRoot (Get-Date -Format 'yyyyMMdd_HHmmss')
        New-Item -ItemType Directory -Path $dst -Force | Out-Null

        if ($DocsDir -and (Test-Path (Join-Path $DocsDir 'settings.xml'))) {
            Copy-Item -LiteralPath (Join-Path $DocsDir 'settings.xml') -Destination (Join-Path $dst 'settings.xml') -Force -ErrorAction SilentlyContinue
        }
        if ($DocsDir -and (Test-Path (Join-Path $DocsDir 'Profiles'))) {
            Copy-Item -LiteralPath (Join-Path $DocsDir 'Profiles') -Destination (Join-Path $dst 'Profiles') -Recurse -Force -ErrorAction SilentlyContinue
        }
        if ($EmuDir -and (Test-Path $EmuDir)) {
            $emuLeaf = Split-Path $EmuDir -Leaf
            Copy-Item -LiteralPath $EmuDir -Destination (Join-Path $dst "emu_$emuLeaf") -Recurse -Force -ErrorAction SilentlyContinue
        }

        Get-ChildItem -LiteralPath $BackupRoot -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -Skip 5 |
            ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }

        Log "state snapshot saved to $dst"
    } catch {
        Log ('state snapshot failed: ' + $_.Exception.Message)
    }
}

Log "--- launcher start ($GameKey)"

if (Get-GameWindowProcess) {
    Log 'game already running with a window -> centering'
    Center-GameWindow
    return
}

$leftovers = Get-Process -Name $ProcessName, $LauncherProcess -ErrorAction SilentlyContinue
if ($leftovers) { Log 'stuck leftovers found -> cleaning'; Stop-Game; Start-Sleep -Milliseconds 800 }

if ($SkipLaunch) { Log 'SkipLaunch set -> done'; return }

$pinRules = Read-PinRules -RuleFile (Get-PinnedGamesFile) -Aliases $Aliases
$pinTarget = if ($detectedExe -and $GameDir) { Join-Path $GameDir $detectedExe } elseif ($ProcessName) { "$ProcessName.exe" } else { $GameExe }
$pinRule = Get-StartupPinRule -Rules $pinRules -ImagePath $pinTarget
$shouldPin = $pinRule -like 'pin:*'
$managed = $false
if ($shouldPin) {
    $managed = Ensure-StartupWatcher
} else {
    Log "startup pin skipped for $ProcessName ($pinRule)"
}

Backup-State

try {
    Start-Process -FilePath $GameExe -WorkingDirectory $GameDir
    Log "started $LauncherFile"
} catch {
    Log ('start failed: ' + $_.Exception.Message)
    exit 1
}

# Only pin games that are opted in (and not blocked). Let the installed watcher
# own affinity when running; fall back to the launcher's pin only if unavailable.
$pinned = $false
$pinDeadline = (Get-Date).AddSeconds(30)
while ($shouldPin -and !$managed -and (Get-Date) -lt $pinDeadline) {
    $g = Get-Process -Name $ProcessName -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($g) {
        if (Test-StartupPinBlocked $ProcessName) {
            Log "backup pin skipped for $ProcessName (startup pin breaks this game)"
            break
        }
        try {
            $original = $g.ProcessorAffinity
            $bits = $original.ToInt64()
            $single = [IntPtr]($bits -band (-$bits))
            if (!$bits -or $single -eq $original) { break }
            $g.ProcessorAffinity = $single
            $pinned = $true
            Log "backup pin on $ProcessName pid=$($g.Id) mask=$single"
        } catch {
            Log ('backup pin failed: ' + $_.Exception.Message)
        }
        break
    }
    Start-Sleep -Milliseconds 60
}
if ($shouldPin -and $managed) { Log 'startup watcher managing affinity' }

$p = Wait-GameWindow $WindowTimeoutSec
if ($p) {
    if (!$pinned -or $p.Id -ne $g.Id) {
        Center-GameWindow 8
        Log "OK: window appeared (pid=$($p.Id))"
        return
    }
    Center-GameWindow
    # Keep the pin through D3D12 init and loading: releasing right after the
    # window appears can hit the same deadlock during D3D12 setup. Release once
    # the working set shows the game is loaded (or after the maximum wait).
    Log "window appeared (pid=$($p.Id)) -> holding pin until loaded (WS >= $ReleaseWorkingSetMB MB or ${PlateauSec}s plateau, max $PostWindowMaxPinSec s)"
    $windowSeen = Get-Date
    $lastGrowAt = $windowSeen
    $peakWS = 0L
    $releaseAt = $null
    $releaseReason = ''
    while ($true) {
        Start-Sleep -Milliseconds 500
        try { $p.Refresh(); if ($p.HasExited) { break } } catch { break }
        $now = Get-Date
        $ws = [int64]$p.WorkingSet64
        if ($ws -gt $peakWS * 1.05) {
            $peakWS = $ws
            $lastGrowAt = $now
        }
        $since = ($now - $windowSeen).TotalSeconds
        if (-not $releaseAt) {
            if ($since -ge $PostWindowMaxPinSec) { $releaseAt = $now; $releaseReason = 'post-window timeout' }
            elseif ($since -ge $PostWindowMinPinSec) {
                if ($ReleaseWorkingSetMB -gt 0 -and $ws -ge ([int64]$ReleaseWorkingSetMB * 1MB)) { $releaseAt = $now; $releaseReason = 'loaded' }
                elseif (($now - $lastGrowAt).TotalSeconds -ge $PlateauSec) { $releaseAt = $now; $releaseReason = 'memory plateau' }
            }
        }
        if ($releaseAt -and ($now - $releaseAt).TotalSeconds -ge $PinReleaseDelaySec) { break }
    }
    try {
        $p.Refresh()
        if (!$p.HasExited -and $p.ProcessorAffinity -eq $single) {
            $p.ProcessorAffinity = $original
            Log "restored mask $original on pid=$($p.Id) ($releaseReason)"
        }
    } catch { Log ('affinity release failed: ' + $_.Exception.Message) }
    Center-GameWindow 5
    Log "OK: window appeared (pid=$($p.Id))"
    return
}

Log "HANG: no window after $WindowTimeoutSec s -> killing stuck process"
Stop-Game

if (-not $NoPopup) {
    try {
        $msg = "$DisplayName did not start.`n`n" +
               "Run game.cmd pin status to check the startup-pin watcher,`n" +
               "or restart Windows once and try again.`n`n" +
               "Your settings and saves are kept in $BackupRoot"
        $sh = New-Object -ComObject WScript.Shell
        $sh.Popup($msg, 30, $DisplayName, 48) | Out-Null
    } catch { }
}
exit 1
