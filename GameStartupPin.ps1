#requires -Version 5.1
<#
.SYNOPSIS
Pins listed game processes to CPU 0 while they start, then releases them.

.DESCRIPTION
Some games deadlock during startup when their threads race across several CPU
cores (see docs/gta-v-enhanced-startup-hang.md). Restricting the game process
to a single core while it initialises makes startup deterministic; once the
main window has been visible for a few seconds the pin is released and the
game runs on all cores again.

The games to watch are listed in pinned_games.txt next to this script
(one exe name or path pattern per line, '*' wildcard, '#' comments).

Actions:
  watch    Run the watcher loop (used by the logon autostart .vbs).
  install  Write the Startup .vbs, stop an old watcher, start a new one.
  remove   Stop the watcher and delete the Startup .vbs.
  status   Show the watch list, autostart and running watcher state.

Use game_startup_pin.cmd as the entry point.
#>
param(
    [ValidateSet('watch', 'install', 'remove', 'status')]
    [string]$Action = 'watch',
    [string]$ConfigFile = '',
    [int]$PinReleaseDelaySec = 3,
    [int]$ReleaseWorkingSetMB = 1800,
    [int]$PostWindowMinPinSec = 10,
    [int]$PlateauSec = 12,
    [int]$PostWindowMaxPinSec = 90,
    [int]$PinTimeoutSec = 120,
    [int]$PollMs = 50,
    [int]$RunSeconds = 0
)

$ErrorActionPreference = 'Continue'
if (-not $ConfigFile) { $ConfigFile = Join-Path $PSScriptRoot 'pinned_games.txt' }
$LogFile = Join-Path $env:LOCALAPPDATA 'GameStartupPin\startup-pin.log'
$AutostartName = 'GameStartupPin-Autostart.vbs'
$AutostartPath = Join-Path ([Environment]::GetFolderPath('Startup')) $AutostartName

function Write-Log([string]$msg) {
    try {
        $dir = Split-Path -Parent $LogFile
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $msg
        Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
    } catch { }
}

# Affinity mask with every logical CPU enabled (0xFF on 8 cores, -1 on 64+).
function Get-FullMask {
    $n = [Environment]::ProcessorCount
    if ($n -ge 64) { return [IntPtr](-1) }
    return [IntPtr]((1L -shl $n) - 1)
}

function Read-Patterns {
    if (-not (Test-Path -LiteralPath $ConfigFile)) { return @() }
    $out = @()
    foreach ($line in (Get-Content -LiteralPath $ConfigFile -ErrorAction SilentlyContinue)) {
        $t = $line.Trim()
        if ($t -and -not $t.StartsWith('#')) { $out += $t }
    }
    return $out
}

function Get-WatcherProcesses {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -match 'GameStartupPin\.ps1'
    }
}

function Stop-Watcher {
    $stopped = @()
    foreach ($w in @(Get-WatcherProcesses)) {
        try {
            Stop-Process -Id $w.ProcessId -Force -ErrorAction Stop
            $stopped += $w.ProcessId
        } catch { }
    }
    return $stopped
}

function Write-Autostart {
    $lines = @(
        "' Logon autostart: pins the games listed in pinned_games.txt to CPU 0 while they start,"
        "' then releases them once their window is visible. Installed by game_startup_pin.cmd."
        "' Delete this file or run game_startup_pin.cmd remove to disable."
        'Set sh = CreateObject("WScript.Shell")'
        ('sh.Run "powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File ""{0}"" -Action watch", 0, False' -f $PSCommandPath)
    )
    Set-Content -LiteralPath $AutostartPath -Value $lines -Encoding ASCII
}

function Invoke-Install {
    $patterns = Read-Patterns
    if ($patterns.Count -eq 0) {
        Write-Host "No game patterns in $ConfigFile. Add at least one exe name, for example GTA5_Enhanced.exe."
        return 1
    }

    $old = @(Stop-Watcher)
    if ($old.Count -gt 0) {
        Write-Host ("Stopped old watcher pid(s): " + ($old -join ', '))
        Start-Sleep -Milliseconds 300
    }

    Write-Autostart

    # Start through the same .vbs that runs at logon so it is fully detached.
    Start-Process -FilePath 'wscript.exe' -ArgumentList ('"{0}"' -f $AutostartPath)

    $watcher = $null
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 200
        $watcher = @(Get-WatcherProcesses) | Select-Object -First 1
        if ($watcher) { break }
    }
    if (-not $watcher) {
        Write-Host "Watcher did not start. Check $LogFile or run the command again."
        return 1
    }

    Write-Host ("Autostart: $AutostartPath")
    Write-Host ("Watcher: running (pid {0})" -f $watcher.ProcessId)
    Write-Host ("Watching: " + ($patterns -join ', '))
    Write-Host ("Log: $LogFile")
    return 0
}

function Invoke-Remove {
    $old = @(Stop-Watcher)
    if ($old.Count -gt 0) { Write-Host ("Stopped watcher pid(s): " + ($old -join ', ')) }
    else { Write-Host 'Watcher was not running.' }

    if (Test-Path -LiteralPath $AutostartPath) {
        Remove-Item -LiteralPath $AutostartPath -Force
        Write-Host ("Removed autostart: $AutostartPath")
    } else {
        Write-Host ("Autostart not present: $AutostartPath")
    }
    return 0
}

function Invoke-Status {
    $patterns = Read-Patterns
    Write-Host ("Config: $ConfigFile")
    if ($patterns.Count -gt 0) { foreach ($p in $patterns) { Write-Host "  $p" } }
    else { Write-Host '  (no entries)' }

    if (Test-Path -LiteralPath $AutostartPath) { Write-Host ("Autostart: $AutostartPath") }
    else { Write-Host 'Autostart: not installed' }

    $w = @(Get-WatcherProcesses)
    if ($w.Count -gt 0) {
        Write-Host ("Watcher: running (pid " + (($w | ForEach-Object { $_.ProcessId }) -join ', ') + ")")
    } else {
        Write-Host 'Watcher: not running'
    }

    Write-Host ("Log: $LogFile")
    if (Test-Path -LiteralPath $LogFile) {
        Get-Content -LiteralPath $LogFile -Tail 3 | ForEach-Object { Write-Host ("  $_") }
    }
    return 0
}

function Invoke-Watch {
    $patterns = Read-Patterns
    if ($patterns.Count -eq 0) { Write-Log 'no patterns in config -> exiting'; return }

    # Fast path: all patterns are plain exe names -> Get-Process -Name (cheap).
    $simpleNames = $true
    foreach ($pat in $patterns) { if ($pat -match '[\*\\/]') { $simpleNames = $false; break } }
    $names = @($patterns | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) } | Select-Object -Unique)

    function Get-Candidates {
        if ($simpleNames) {
            $list = @()
            foreach ($n in $names) { $list += Get-Process -Name $n -ErrorAction SilentlyContinue }
            return $list
        }
        $list = @()
        foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
            try {
                $path = $p.Path
                if (-not $path) { continue }
                foreach ($pat in $patterns) {
                    if ($path -like $pat) { $list += $p; break }
                }
            } catch { }
        }
        return $list
    }

    $tracked = @{}   # pid -> state hashtable
    $ignored = @{}   # pid -> $true (pre-existing, not pinnable, or already released)

    # Processes already running when the watcher starts are NOT touched
    # (prevents pinning a game that is already in play after a watcher restart).
    foreach ($p in @(Get-Candidates)) {
        $ignored[$p.Id] = $true
        Write-Log ("pre-existing {0} pid={1} ignored" -f $p.ProcessName, $p.Id)
    }

    $startedAt = Get-Date
    Write-Log ("watcher started: patterns=[{0}] cores={1} pollMs={2}" -f ($patterns -join ', '), [Environment]::ProcessorCount, $PollMs)

    while ($true) {
        if ($RunSeconds -gt 0 -and ((Get-Date) - $startedAt).TotalSeconds -ge $RunSeconds) { Write-Log 'run time reached -> exiting'; break }

        # 1) discover newly started matching processes and pin them immediately
        foreach ($p in @(Get-Candidates)) {
            $key = $p.Id
            if ($tracked.ContainsKey($key) -or $ignored.ContainsKey($key)) { continue }
            try {
                $p.Refresh()
                $p.ProcessorAffinity = [IntPtr]1
                $tracked[$key] = @{
                    Pid = $key; Name = $p.ProcessName; PinnedAt = Get-Date
                    WindowSeenAt = $null; PeakWS = [int64]0; LastGrowAt = $null
                    ReadyAt = $null; ReadyReason = $null; Released = $false
                }
                Write-Log ("pinned {0} pid={1} to CPU 0 for startup" -f $p.ProcessName, $key)
            } catch {
                $ignored[$key] = $true
                Write-Log ("could not pin {0} pid={1}: {2}" -f $p.ProcessName, $key, $_.Exception.Message)
            }
        }

        # 2) release the pin once the window has been up for a few seconds
        foreach ($key in @($tracked.Keys)) {
            $t = $tracked[$key]
            $p = Get-Process -Id $key -ErrorAction SilentlyContinue
            if (-not $p) {
                $ignored[$key] = $true
                $tracked.Remove($key)
                Write-Log ("{0} pid={1} exited (pin {2:0.0}s, released={3})" -f $t.Name, $key, ((Get-Date) - $t.PinnedAt).TotalSeconds, $t.Released)
                continue
            }
            if ($t.Released) { continue }

            $now = Get-Date
            if (-not $t.WindowSeenAt) {
                try {
                    $p.Refresh()
                    if ($p.MainWindowHandle -ne 0) {
                        $t.WindowSeenAt = $now
                        $t.PeakWS = [int64]$p.WorkingSet64
                        $t.LastGrowAt = $now
                        Write-Log ("window appeared for {0} pid={1} after {2:0.0}s -> holding pin until loaded" -f $t.Name, $key, ($now - $t.PinnedAt).TotalSeconds)
                    }
                } catch { }
            }

            if (-not $t.WindowSeenAt) {
                if (($now - $t.PinnedAt).TotalSeconds -ge $PinTimeoutSec) {
                    try { $p.ProcessorAffinity = Get-FullMask } catch { }
                    Write-Log ("timeout: no window after {0}s for {1} pid={2} -> pin released (game may be hung)" -f $PinTimeoutSec, $t.Name, $key)
                    $t.Released = $true
                }
                continue
            }

            # Hold the pin through the D3D12 init / loading phase too: releasing right
            # after the window appears can hit the same deadlock during D3D12 setup.
            # Release once the process is clearly loaded (working set above the
            # threshold), or when the working set has stopped growing (small games),
            # or after a maximum wait.
            $ws = [int64]0
            try { $p.Refresh(); $ws = [int64]$p.WorkingSet64 } catch { }
            if ($ws -gt [int64]($t.PeakWS * 1.05)) { $t.PeakWS = $ws; $t.LastGrowAt = $now }
            $sinceWindow = ($now - $t.WindowSeenAt).TotalSeconds

            if (-not $t.ReadyAt) {
                $reason = $null
                if ($sinceWindow -ge $PostWindowMinPinSec) {
                    if ($ReleaseWorkingSetMB -gt 0 -and $ws -ge ([int64]$ReleaseWorkingSetMB * 1MB)) { $reason = 'loaded' }
                    elseif ($sinceWindow -ge $PlateauSec -and (($now - $t.LastGrowAt).TotalSeconds -ge $PlateauSec)) { $reason = 'plateau' }
                    elseif ($sinceWindow -ge $PostWindowMaxPinSec) { $reason = 'max wait' }
                }
                if ($reason) {
                    $t.ReadyAt = $now
                    $t.ReadyReason = $reason
                    Write-Log ("{0} pid={1} ready ({2}: WS={3} MB, {4:0.0}s after window) -> releasing pin in {5}s" -f $t.Name, $key, $reason, [int]($ws / 1MB), $sinceWindow, $PinReleaseDelaySec)
                }
            }

            if ($t.ReadyAt -and (($now - $t.ReadyAt).TotalSeconds -ge $PinReleaseDelaySec)) {
                try {
                    $p.ProcessorAffinity = Get-FullMask
                    Write-Log ("released CPU pin on {0} pid={1} (all cores, after {2:0.0}s pinned)" -f $t.Name, $key, ($now - $t.PinnedAt).TotalSeconds)
                } catch {
                    Write-Log ("affinity release failed on {0} pid={1}: {2}" -f $t.Name, $key, $_.Exception.Message)
                }
                $t.Released = $true
            }
        }

        Start-Sleep -Milliseconds $PollMs
    }
}

switch ($Action) {
    'install' { exit (Invoke-Install) }
    'remove'  { exit (Invoke-Remove) }
    'status'  { exit (Invoke-Status) }
    'watch'   { Invoke-Watch }
}
