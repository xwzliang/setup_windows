# GTA V Enhanced startup hang (RUNE) on this VM — findings and fix

The RUNE release of GTA V Enhanced v1.0.1158.13 hangs at startup on this
machine: `PlayGTAV.exe` starts `GTA5_Enhanced.exe`, the process stays alive at
~135 MB with no window, and a 0-byte `.dmp` appears after about a minute.

Rebooting sometimes helped, resetting game folders sometimes helped, and the
problem kept coming back. This document records what was actually wrong, what
was ruled out, and the fix that is now installed by the scripts in this repo.

## TL;DR

- It is a **startup thread-race deadlock inside the RUNE crack's proxy DLLs**
  (game folder `version.dll` → `RUNE64.dll` → `socialclub.dll`), not a Windows,
  Steam, driver or saved-state problem.
- **Fix:** restrict `GTA5_Enhanced.exe` to **CPU 0** from the moment it is
  created until it has finished loading (window up and working set past
  ~1.8 GB, ~30 s), then release it to all cores. A generic logon watcher
  (`GameStartupPin.ps1`) does this for every exe listed in `pinned_games.txt`,
  no matter how the game is launched.
- The window opened on a **secondary virtual display** (at x=1920) instead of
  the primary monitor, so a small watcher (`Center-GTAV.ps1`) re-centres it.
- Reducing the VM from 64 to 8 cores (one CCD) **did not remove the need for
  the pin** — an unpinned launch on 8 cores still hangs.

## Environment

| Item | Value |
| --- | --- |
| Machine | Windows VM on Proxmox (QEMU/Q35), host AMD EPYC 9654 |
| vCPU | 8 (was 64), pinned to one CCD |
| Memory | 200 GB |
| GPU | RTX 4090 passed through, plus a virtual *Microsoft Basic Display Adapter* |
| Display | Primary `\\.\DISPLAY2` (RTX 4090) at (0,0) 1920x1080@60; virtual `\\.\DISPLAY1` 1024x768 at (1920,0) |
| Game | GTA V Enhanced v1.0.1158.13, RUNE release, `C:\Program Files (x86)\Grand Theft Auto V Enhanced` |
| Launch chain | `PlayGTAV.exe` (patched redirector, sections `RNE0/RNE1/RNE2`) → `GTA5_Enhanced.exe`; crack DLLs `version.dll` → `RUNE64.dll` → `socialclub.dll`; `socialclub_emu.ini` (`UserName=RUNE`, `UserId=101001101010`, `Offline=true`) |

## Symptoms

- `PlayGTAV.exe` stays in the background forever; `GTA5_Enhanced.exe` sits at
  ~124–138 MB, 75–78 threads, ~3 s CPU, `MainWindowHandle = 0`.
- After ~60 s a **0-byte `.dmp`** is written to
  `%LOCALAPPDATA%\Rockstar Games\GTAV Enhanced\CrashLogs`.
- After a reboot the first launch sometimes worked; the next launch after
  closing the game hung; after two more reboots even the first launch hung.
- When the game did start, its window appeared at `(1472,-156)` — centred on
  the 1024x768 virtual display instead of the 1920x1080 primary monitor.

## Diagnosis

### Thread state of a hung process

Dumping thread stacks of a hung `GTA5_Enhanced.exe` (SuspendThread +
GetThreadContext + stack scan resolved against module exports):

- The **main thread** is in `ntdll!ZwWaitForSingleObject` on a *Thread* handle
  (the thread started at `GTA5_Enhanced.exe+0x138660`), looping in a ~3.6 s
  poll. That thread's stack is inside `wbemprox.dll` / `wbemcomn.dll` /
  `combase.dll` (a WMI/COM call).
- That thread and several others are parked in
  `ntdll!ZwWaitForAlertByThreadId` on the **same futex at
  `VERSION.dll+0xff080`** — the game-folder `version.dll`, which is the RUNE
  proxy DLL. The other waiters include threads with `nvwgf2umx.dll` /
  `D3D12Core.dll` stacks and one `RUNE64.dll` thread (stack includes
  `dbgcore.dll` / `DbgHelp`).

In other words: during startup the crack's proxy DLL takes an init lock and the
game threads plus the D3D12/NVIDIA driver threads all wait on it; the init
never completes. The game process is not busy, it is deadlocked.

### Second deadlock during D3D12 init (why the pin is held until loaded)

Releasing the pin right after the window appears is not enough. In one test the
window came up at 311 MB while D3D12 init was just starting, the pin was
released 10 s later, and the process froze at 311 MB with the same signature:
a thread with `D3D12Core.dll` / `nvwgf2umx.dll` frames and a `RUNE64.dll`
thread both parked on the `VERSION.dll` futex. The same release timing had
worked minutes earlier, so this is the same race hit later, during D3D12
device/pipeline setup.

Sampling a pinned launch shows the game is still busy long after the window
appears:

```text
246 MB (window) -> 358 MB (+2 s) -> 1244 MB (+4 s) -> 1607 MB (+6 s) -> 2018 MB (+8 s) -> 2048 MB (+10 s)
```

D3D12 init happens in the first few seconds after the window, so the pin is
held until the working set shows loading is done (>= 1800 MB) and only then
released.

### WMI was a red herring

The game queries `ROOT\CIMV2\Security\MicrosoftVolumeEncryption` once and gets
`0x80041003` (access denied). This happens in **both** working and hung runs,
the WMI service itself is healthy (other namespaces answer in <1 s), and a
successful run simply logged a `StorageWMI provider started` event right after
the denied connect. Restarting `Winmgmt` and launching elevated did not help
(see below), so WMI is part of the waiting path but not the cause.

### Ruled out — one suspect removed at a time, then launched

Every test below was done while the hang was reproducible, relaunching after
each change:

| Suspect | Test | Result |
| --- | --- | --- |
| RUNE emu profile `C:\Users\Public\Documents\Socialclub\RUNE\GTAV Enhanced\101001101010` | moved away | still hangs |
| `Documents\Rockstar Games\Social Club` | moved away | still hangs |
| `Documents\Rockstar Games\GTAV Enhanced` (`settings.xml` + 29 MB pipeline cache) | moved away | still hangs |
| `%LOCALAPPDATA%\NVIDIA\DXCache` files written during the last good session (incl. a 268 MB `.nvph`) | deleted | still hangs |
| Steam autostart | killed `steam.exe` + all `steamwebhelper` right after boot | still hangs (and the first hang happened *before* `steam.exe` started) |
| Xbox Game Bar / NVIDIA overlay | killed | still hangs (Game Bar was not even running; overlay respawns via `nvcontainer`) |
| Explorer shell state | restarted `explorer.exe` | still hangs |
| WMI service | `Restart-Service Winmgmt -Force` (elevated), then relaunch | still hangs |
| Elevated launch | game started as administrator | still hangs |
| Display state | refresh rate 60 → 50 → 60 Hz | still hangs |
| Leftover `PlayGTAV.exe` | killed before launch | still hangs |
| Pure timing luck | 6 launches in a row | 6/6 hang — deterministic, not a race you can retry |
| CPU count | 64 vCPU → 8 vCPU (one CCD), unpinned launch | still hangs |
| Reboot / sign-out | 3 reboots, sign-out | sometimes works, never reliable |

### Why a reboot sometimes worked

Nothing on disk is poisoned — that is why deleting state folders never helped.
A fresh session changes thread scheduling and I/O timing just enough that the
crack's init occasionally wins the race. It is luck, not a fix.

### Why the Proxmox VM matters

- With 64 logical CPUs the game's threads all start in parallel, which is the
  worst case for a startup once-init race. That is why the game hung almost
  every time. Reducing to 8 cores (one CCD) makes the race less likely but
  does not remove the deadlock — the pinned launch is still required.
- The passed-through GPU comes with an extra virtual display adapter. The game
  (borderless, `Windowed=3`, `AdapterIndex=0`) picks the display at (1920,0)
  and opens there, which is why the window was cut off at the right screen edge.

### Side finding: `settings.xml` encoding

`settings.xml` must be UTF-8 **without BOM**. Using
`Set-Content -Encoding UTF8` (Windows PowerShell 5.1) adds a BOM and the game
hangs on that too. Write it with
`[IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($false))`.

## Fix

### 1. Startup CPU pin — generic, works for any game

`GameStartupPin.ps1` runs hidden at logon (`Startup\GameStartupPin-Autostart.vbs`).

1. Every 50 ms it checks for processes whose exe name/path matches
   `pinned_games.txt` (default: `GTA5_Enhanced.exe`).
2. A newly created matching process is immediately restricted to CPU 0
   (`ProcessorAffinity = 1`).
3. The pin is held while the game starts **and loads**. It is released
   (`(1 << cores) - 1`, e.g. `0xFF` on 8 cores) once the main window exists
   and one of these is true:
   - the working set is at least 1800 MB (GTA V: reached ~10 s after the
     window) — the `loaded` case, released 3 s later;
   - the working set has not grown by more than 5 % for 12 s after the
     window (small games) — the `plateau` case;
   - 90 s have passed since the window appeared — the `max wait` case.
4. If no window appears within 120 s the pin is released anyway and the log
   notes the timeout.
5. Processes already running when the watcher starts are ignored, so
   restarting the watcher during a game session is safe.

Because it watches process creation, it works no matter how the game is
started: original shortcut, the centred launcher, Steam, Epic, a Rockstar
launcher, anything.

Why this fixes it: on a single core the game's threads are scheduled one after
another, so the first thread through the crack's init path takes the lock and
finishes before the others race it.

Config (`pinned_games.txt`, one entry per line, `*` wildcard, `#` comments):

```text
GTA5_Enhanced.exe
```

Log: `%LOCALAPPDATA%\GameStartupPin\startup-pin.log`.

### 2. Window centring — GTA V specific

`Center-GTAV.ps1` runs at logon with `-Forever`. It looks for visible
top-level windows of class `sgaWindow` (or process `GTA5_Enhanced`) and moves
them to the centre of the **primary** monitor with `SetWindowPos`
(`SWP_NOZORDER | SWP_NOACTIVATE`, DPI aware). Log:
`%LOCALAPPDATA%\GTAV_Tools\center.log`.

### 3. Centred launcher with state snapshots

The desktop shortcut **GTA V (Centered).vbs** (written by `gta_v_setup.cmd`)
runs `Launch-GTAV.ps1`, which:

- exits if the game already has a window; kills stuck leftovers otherwise,
- snapshots `settings.xml`, `Profiles` (saves) and the RUNE emu profile into
  `%USERPROFILE%\GTAV_state_backups\auto\<timestamp>\` (keeps the last 5),
- starts `PlayGTAV.exe`, pins `GTA5_Enhanced.exe` to CPU 0 as a backup for the
  watcher, waits up to 90 s for the window, holds the pin until the working
  set reaches 1800 MB (or 90 s after the window), then releases it,
- shows a popup if the game still does not start.

Log: `%LOCALAPPDATA%\GTAV_Tools\launch.log`.

### Where the game keeps its state

| What | Where |
| --- | --- |
| Graphics / game settings | `Documents\Rockstar Games\GTAV Enhanced\settings.xml` |
| Story-mode saves | `Documents\Rockstar Games\GTAV Enhanced\Profiles\<id>\SGTA5000x` |
| RUNE emu profile | `Public\Documents\Socialclub\RUNE\GTAV Enhanced\101001101010\` (`cfg.dat`, `pc_settings.bin`) |

Rebooting never reset any of these. The only time settings were lost was when
the emu folder was deliberately reset as an early (wrong) workaround.

## Scripts

| File | Purpose |
| --- | --- |
| `game_startup_pin.cmd` | Entry point: `install` (default), `remove`, `status` for the generic watcher. |
| `GameStartupPin.ps1` | Watcher loop and install/remove/status logic. |
| `pinned_games.txt` | Watch list (exe names or path patterns). |
| `gta_v_setup.cmd` | Entry point: `install` (default), `remove`, `status` for the GTA V launcher, centring autostart and pin rule. |
| `Setup-GTAV.ps1` | Writes the Startup/Desktop `.vbs` launchers and restarts the centring watcher. |
| `Center-GTAV.ps1` | Centres the GTA V window on the primary monitor. |
| `Launch-GTAV.ps1` | Snapshot → launch → pin → release → popup on failure. |

## Usage

```powershell
.\game_startup_pin.cmd            # install autostart + start the watcher now
.\game_startup_pin.cmd status     # watch list, autostart, running watcher, last log lines
.\game_startup_pin.cmd remove     # stop watcher, delete autostart

.\gta_v_setup.cmd                 # install GTA V launcher + centring + pin rule
.\gta_v_setup.cmd status
.\gta_v_setup.cmd remove          # removes the desktop launcher and centring autostart
.\gta_v_setup.cmd install "D:\Games\Grand Theft Auto V Enhanced"   # custom install folder
```

To protect another game, add its main exe name (the one that opens the window)
to `pinned_games.txt`; nothing else is needed.

## Verification (2026-12-28, 8 vCPU, unpinned launch path)

Launched through the **original** `Grand Theft Auto V Enhanced.lnk` (which goes
straight to `PlayGTAV.exe` without any pin logic):

```text
startup-pin.log   (launch via the original Grand Theft Auto V Enhanced.lnk)
12:22:28 pinned GTA5_Enhanced pid=18736 to CPU 0 for startup
12:22:45 window appeared for GTA5_Enhanced pid=18736 after 16.7s -> holding pin until loaded
12:22:55 GTA5_Enhanced pid=18736 ready (loaded: WS=2048 MB, 10.0s after window) -> releasing pin in 3s
12:22:58 released CPU pin on GTA5_Enhanced pid=18736 (all cores, after 29.7s pinned)

working set while pinned: 246 MB (window) -> 1244 (+2s) -> 1607 (+4s) -> 2018 (+6s)
after release: 2605 MB, affinity 255 (0xFF = all 8 cores), 114 threads, responding

center.log
moved hwnd=1575842 from (1472,-156) size 1920x1080 -> (0,0) ok=True

launch.log        (launch via the desktop GTA V (Centered).vbs)
12:23:24 started PlayGTAV.exe
12:23:24 pinned GTA5_Enhanced pid=19412 to CPU 0 for startup
12:23:41 window appeared (pid=19412) -> holding pin until loaded (WS >= 1800 MB, max 90 s)
12:23:55 released CPU pin (all cores, mask 255) on pid=19412 (WS=2529 MB)
12:23:55 OK: window appeared (pid=19412)
```

Earlier in the day, releasing 10 s after the window (without the load check)
worked twice and deadlocked once during D3D12 init — see "Second deadlock
during D3D12 init".

Without the watcher the same shortcut hangs deterministically at ~124 MB with
no window.

## Open-source alternatives considered

Checked online for an existing mature tool that does "pin during startup, then
release automatically". None does exactly that:

| Tool | License / size | What it does | Why it does not fit |
| --- | --- | --- | --- |
| [Process Governor](https://github.com/lowleveldesign/process-governor) (`procgov`) | MIT, ~840 stars, C# | Launches a process under a job object with `--cpu=0x1` / `--cpu=N`, optional Windows service with saved rules (`--install`) | The limit lasts the whole session; changing it needs a named job and a second `procgov` call. No release after the window appears, so the game would stay on one core |
| [ThreadPilot](https://github.com/PrimeBuild-pc/ThreadPilot) | open source, ~100 stars, C# | Process Lasso–style CPU sets, priorities, saved per-process rules | Persistent rules only |
| Process Lasso (Bitsum) | freeware, closed source | Per-process CPU affinity rules applied at start | Persistent, not open source |
| `start /affinity 1 game.exe`, Task Manager | built into Windows | Static affinity | Persistent and manual |

So the watcher here is a small purpose-built complement; it is only ~250 lines
of PowerShell and has no dependencies.

## Notes and limitations

- The watcher runs as the logged-in user. Games started with *Run as
  administrator* cannot be opened by it (the log shows `could not pin ... :
  Access is denied`); run the watcher elevated as well in that case.
- Plain exe names use a cheap `Get-Process -Name` poll. Wildcard/path patterns
  fall back to enumerating all processes each poll; prefer exe names.
- Startup takes ~30 s while pinned (17 s to the window + ~10 s loading); after
  the release the game runs on all cores normally.
- Well-behaved games are never touched — only exes listed in
  `pinned_games.txt` are pinned.
- The original `Grand Theft Auto V Enhanced.lnk` works again because the
  watcher pins any launch; the desktop `GTA V (Centered).vbs` adds the state
  snapshot and the failure popup.
- `gta_v_setup.cmd` assumes the game is in
  `C:\Program Files (x86)\Grand Theft Auto V Enhanced` unless a folder is
  passed as the second argument.
