#requires -Version 5.1
<#
.SYNOPSIS
Keeps a game window centred on the primary monitor.

.DESCRIPTION
On VMs or multi-display setups where a game opens on a secondary virtual
display (for example, Microsoft Basic Display Adapter at x=1920), this script
polls for the game window and moves it to the centre of the primary monitor
with SetWindowPos.

  -Forever      keep watching across game sessions (used by the logon autostart)
  -Once         centre once and exit (for testing)
  -DurationSec  centre repeatedly for N seconds and exit (used by Launch-Game.ps1)
  -Launch       start the game launcher first, then watch

Installed by game.cmd. Log: %LOCALAPPDATA%\GTAV_Tools\center.log
#>
param(
    [string]$Game = 'gtave',
    [switch]$Launch,
    [switch]$Forever,
    [switch]$Once,
    [int]$DurationSec = 0,
    [string]$TargetClass,
    [string]$TargetProcess,
    [string]$GameExe,
    [string]$LogFile
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'GameAliases.ps1')
$Aliases = Read-ProgramAliases
$GameKey = $Game.Trim().ToLowerInvariant()
if (-not $Aliases.ContainsKey($GameKey)) {
    throw "Unknown alias '$Game'. Valid aliases: $(($Aliases.Keys | Sort-Object) -join ', ')."
}
$Profile = $Aliases[$GameKey]
if (-not $PSBoundParameters.ContainsKey('TargetClass')) { $TargetClass = $Profile.windowClass }
if (-not $TargetProcess) { $TargetProcess = $Profile.processName }
if (-not $GameExe -and $Profile.launcher -and $Profile.gameDir) { $GameExe = Join-Path $Profile.gameDir $Profile.launcher }
if (-not $LogFile) { $LogFile = Join-Path $env:LOCALAPPDATA (Join-Path $Profile.logSubdir 'center.log') }

$cs = @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class GameWin
{
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X, Y; }

    [StructLayout(LayoutKind.Sequential)]
    public struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }

    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassNameW(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT pt, uint flags);
    [DllImport("user32.dll")] public static extern bool GetMonitorInfoW(IntPtr hMon, ref MONITORINFO mi);
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    public static bool MakeDpiAware()
    {
        try { return SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { return false; }
    }
}
'@

Add-Type -TypeDefinition $cs -ErrorAction Stop
[void][GameWin]::MakeDpiAware()

function Log([string]$msg) {
    try {
        $dir = Split-Path -Parent $LogFile
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $line = "{0:yyyy-MM-dd HH:mm:ss} {1}" -f (Get-Date), $msg
        Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
    } catch { }
}

function Get-PrimaryMonitorRect {
    $pt = New-Object 'GameWin+POINT'
    $pt.X = 0; $pt.Y = 0
    $hmon = [GameWin]::MonitorFromPoint($pt, 1)   # MONITOR_DEFAULTTOPRIMARY
    $mi = New-Object 'GameWin+MONITORINFO'
    $mi.cbSize = [System.Runtime.InteropServices.Marshal]::SizeOf([type]'GameWin+MONITORINFO')
    [void][GameWin]::GetMonitorInfoW($hmon, [ref]$mi)
    return $mi.rcMonitor
}

function Get-GameWindows {
    $result = New-Object System.Collections.ArrayList
    $cb = [GameWin+EnumWindowsProc]{
        param($h, $l)
        try {
            if ([GameWin]::IsWindowVisible($h)) {
                $sb = New-Object System.Text.StringBuilder 256
                [void][GameWin]::GetClassNameW($h, $sb, 256)
                $cls = $sb.ToString()
                $p = 0
                [void][GameWin]::GetWindowThreadProcessId($h, [ref]$p)
                $name = ''
                try { $name = (Get-Process -Id $p -ErrorAction Stop).ProcessName } catch { }
                if (($TargetClass -and $cls -eq $TargetClass) -or ($TargetProcess -and $name -eq $TargetProcess)) {
                    [void]$result.Add($h)
                }
            }
        } catch { }
        return $true
    }
    [void][GameWin]::EnumWindows($cb, [IntPtr]::Zero)
    return $result
}

$script:LoggedFailures = @{}

function Center-GameWindows {
    $mon = Get-PrimaryMonitorRect
    $monW = $mon.Right - $mon.Left
    $monH = $mon.Bottom - $mon.Top
    $moved = 0
    foreach ($h in (Get-GameWindows)) {
        $r = New-Object 'GameWin+RECT'
        if (-not [GameWin]::GetWindowRect($h, [ref]$r)) { continue }
        $w = $r.Right - $r.Left
        $hh = $r.Bottom - $r.Top
        if ($w -le 0 -or $hh -le 0) { continue }
        # Never push an oversized window to negative coordinates where edges are hidden.
        $x = if ($w -gt $monW) { $mon.Left } else { $mon.Left + [int][Math]::Floor(($monW - $w) / 2) }
        $y = if ($hh -gt $monH) { $mon.Top } else { $mon.Top + [int][Math]::Floor(($monH - $hh) / 2) }
        if ($r.Left -ne $x -or $r.Top -ne $y) {
            $flags = 0x0004 -bor 0x0010   # SWP_NOZORDER | SWP_NOACTIVATE
            $ok = [GameWin]::SetWindowPos($h, [IntPtr]::Zero, $x, $y, $w, $hh, $flags)
            if ($ok) {
                Log ("moved hwnd={0} from ({1},{2}) size {3}x{4} -> ({5},{6}) ok=True" -f $h, $r.Left, $r.Top, $w, $hh, $x, $y)
                $moved++
            } else {
                $err = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
                $failKey = "$h`:$err"
                if (-not $script:LoggedFailures.ContainsKey($failKey)) {
                    $script:LoggedFailures[$failKey] = $true
                    $hint = if ($err -eq 5) { ' (access denied; game may be running elevated)' } else { '' }
                    Log ("moved hwnd={0} from ({1},{2}) size {3}x{4} -> ({5},{6}) ok=False err={7}{8}" -f $h, $r.Left, $r.Top, $w, $hh, $x, $y, $err, $hint)
                }
            }
        }
    }
    return $moved
}

Log ("start Launch={0} Forever={1} Once={2} DurationSec={3} class='{4}' proc='{5}'" -f $Launch, $Forever, $Once, $DurationSec, $TargetClass, $TargetProcess)

if ($Launch) {
    $wd = Split-Path -Parent $GameExe
    try {
        Start-Process -FilePath $GameExe -WorkingDirectory $wd
        Log "launched $GameExe"
    } catch {
        Log ("launch failed: " + $_.Exception.Message)
    }
}

if ($Once) {
    $n = Center-GameWindows
    Log "once done, moved=$n"
    exit 0
}

if ($DurationSec -gt 0) {
    $deadline = (Get-Date).AddSeconds($DurationSec)
    $totalMoved = 0
    do {
        $totalMoved += (Center-GameWindows)
        if ((Get-Date) -ge $deadline) { break }
        Start-Sleep -Milliseconds 500
    } while ($true)
    Log "duration=${DurationSec}s done, moved=$totalMoved"
    exit 0
}

$gameSeen = $false
$goneCount = 0
$started = Get-Date

while ($true) {
    Start-Sleep -Milliseconds 1000
    $running = @(Get-Process -Name $TargetProcess -ErrorAction SilentlyContinue).Count -gt 0
    if ($running) {
        $gameSeen = $true
        $goneCount = 0
        [void](Center-GameWindows)
    } elseif ($gameSeen) {
        $goneCount++
        if ($goneCount -ge 5) {
            Log 'game exited'
            if (-not $Forever) { break }
            $gameSeen = $false
            $goneCount = 0
        }
    } elseif (-not $Forever -and ((Get-Date) - $started).TotalSeconds -gt 300) {
        Log 'game did not appear within 300s; exit'
        break
    }
}

Log 'end'
