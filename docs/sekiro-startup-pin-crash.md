# Sekiro startup-pin crash — findings and fix

`game.cmd sekiro` started Sekiro (v1.2.0.0), the player chose NEW GAME and
watched the opening movie, and the game then disappeared without an error
dialog. The crash reproduces at the end of the opening movie every time the
startup-pin watcher pinned `sekiro.exe` to one CPU during startup. Sekiro does
not need the pin and runs with a visibly smaller thread pool when pinned.

## TL;DR

- **Cause:** the global startup-pin watcher (`game.cmd pin`) pins every
  `C:\Games\*` game to one CPU for 20–40 s after launch. Sekiro does not need
  that workaround and does not survive it: when the opening movie ends, the
  game crashes with `0xc0000005` at `sekiro.exe+0x1e68c6` inside its GXBS task
  system (a task object's vtable pointer is no longer a pointer).
- **Fix:** `sekiro.exe` is now in the watcher's never-pin list
  (`$script:PinBlockedImages` in `games/GameAliases.ps1`), so it is skipped by
  the watcher, by the launcher's backup pin and by `game.cmd check` even when
  `games/games.txt` lists it explicitly or `@auto` matches it. `game.cmd
  sekiro` still launches the game; only the pin is skipped.
- A launch through `game.cmd sekiro` after the change is never pinned and
  reaches the title screen with its full thread pool (91–94 threads instead
  of 76–80 when pinned).

## Environment

| Item | Value |
| --- | --- |
| Game | Sekiro: Shadows Die Twice v1.2.0.0 (`C:\Games\Sekiro Shadows Die Twice\sekiro.exe`), CODEX release (`codex64.dll`, `steam_emu.ini`) |
| Machine | Windows VM, 8 logical CPUs, 200 GB RAM, RTX 4090 passthrough |
| Launch path | `game.cmd sekiro` → `games/Launch-Game.ps1` → `sekiro.exe`, watcher from logon autostart |
| Display | Fullscreen 1920x1080 (`%APPDATA%\Sekiro\GraphicsConfig.xml`) |

## Symptoms

- `game.cmd sekiro` prints `Starting Sekiro Shadows Die Twice (sekiro)`, the
  window opens on `PRESS ANY BUTTON`, the menu appears, NEW GAME starts the
  opening movie (`movie\openingmovie.bk2`, 5585 frames at 30 fps = 3 min 06 s).
- The screen goes black when the movie ends, then the process disappears with
  no dialog.
- `%LOCALAPPDATA%\GameStartupPin\startup-pin.log` shows the pin and release:

```text
00:25:39.320 pinned sekiro pid=15872 mask=1 original=255 (pin: sekiro.exe)
00:25:39.890 window appeared for sekiro pid=15872
00:26:00.745 restored sekiro pid=15872 mask=255 after 21.4s (memory plateau)
00:38:23.146 pinned sekiro pid=3316 mask=1 original=255 (pin: sekiro.exe)
00:38:59.382 restored sekiro pid=3316 mask=255 after 36.2s (memory plateau)
```

## Diagnosis

### Crash signature

Both crashes produced the same WER report (Application Error 1000, bucket
`1652670382708148802`) and an identical minidump
(`%LOCALAPPDATA%\CrashDumps\sekiro.exe.<pid>.dmp`):

| Field | Value |
| --- | --- |
| Exception | `0xc0000005` (access violation), fault offset `0x1e68c6` |
| Faulting module | `sekiro.exe` 1.2.0.0 |
| Instruction | `call qword ptr [rax+8]` with `rax=0x530000` (pid 15872) / `0x540000` (pid 3316) |
| Object | `rcx=0x4ee3dd08` in both dumps, `[rcx]=rax` |
| Threads | 79 at crash time |

`0x1401e68a0` is a virtual method of the RTTI class
`.?AVGInternalForTask@Tasks@GXBS@@` (the game's GXBS task system). It reads a
task object pointer from `[this+8]`, loads its vtable pointer and calls slot
1. In both dumps that object's first qword is a small non-pointer value
(`0x530000`/`0x540000`), so the task's implementation object was corrupted or
reused before the movie ended.

### Crash timing

The movie is 186 s long. Both crashes line up with the end of the movie, not
with the pin or its release:

| Run | Pinned | Movie started | Crash | Delay after movie |
| --- | --- | --- | --- | --- |
| pid 15872 | mask 1 for 21.4 s from 00:25:39 | ~00:29:11 | 00:32:17 | ~0 s |
| pid 3316 | mask 1 for 36.2 s from 00:38:23 | 00:39:32 (save written) | 00:42:44 | ~6 s |

The pin was restored 3.5–6 minutes before each crash, so the crash is not the
affinity change itself. It is the startup phase under the pin that leaves the
task system broken: the pinned runs stay at 76–80 threads for their whole
life, while an unpinned launch runs at 91–94 threads on the title screen. The
GXBS task system sizes its worker pool when it starts, so pinning the first
20–40 seconds leaves the game with a reduced pool that breaks when the movie
task graph completes.

### A/B result

| Launch | Pinned? | Threads | Result |
| --- | --- | --- | --- |
| `game.cmd sekiro` (pid 15872) | yes, mask 1 for 21.4 s | 79 at crash | crash at the end of the movie, `0xc0000005` at `sekiro.exe+0x1e68c6` |
| `game.cmd sekiro` (pid 3316) | yes, mask 1 for 36.2 s | 79 at crash | crash at the end of the movie, same offset |
| `game.cmd sekiro` (pid 1556) | yes, mask 1 for 32.9 s | 76–80 | title screen, no crash (killed before NEW GAME) |
| direct `sekiro.exe` (pid 14048), no watcher, no launcher | no | 101 | title screen, menu, NEW GAME, movie; no crash event and still alive 10+ min later |
| `game.cmd sekiro` after the fix (pid 8072) | no | 91–94 | title screen, affinity `255` from the first sample, no `pinned sekiro` log entry |

The launcher itself changes nothing else for Sekiro: it has no docs/emu
folders, so the state snapshot is a no-op, and `Center-Game.ps1` logged
`moved=0` (the window is already at 0,0 1920x1080). The only difference
between the rows is the affinity pin.

Two limits of the A/B test: the unpinned run's window was minimized during
the movie (the movie file stayed locked 7 minutes later, so playback stalled
and the movie end was never reached in the foreground), and synthetic input
(`SendInput`, `PostMessage`) is ignored by the title screen in this VM, so the
NEW GAME path could only be driven by real input. The crash itself is
reproducible 2/2 under the pin with an identical signature; after the fix the
game no longer gets the pin.

Note: a fullscreen game window is black in GDI captures (`ImageGrab`,
`PrintWindow`); use DXGI Desktop Duplication to see it.

## Fix

- `games/GameAliases.ps1`: `$script:PinBlockedImages = @('sekiro.exe')` and
  `Test-StartupPinBlocked`, shared by the watcher and the launcher.
- `games/GameStartupPin.ps1`: `Get-GameRule` returns
  `skip: startup pin breaks this game` for blocked images before explicit
  include/exclude rules; `game.cmd pin status` prints `never pinned: sekiro.exe`.
- `games/Launch-Game.ps1`: the backup pin (used only when the watcher is not
  running) skips blocked images and logs
  `backup pin skipped for sekiro (startup pin breaks this game)`.
- `games/Setup-Game.ps1`: `game.cmd status <alias>` reports
  `Startup pin: sekiro.exe (sekiro) is skipped (startup pin breaks this game)`.
- `games/games.txt` can keep `sekiro = sekiro.exe`; the block list wins over
  it. To pin a blocked game again, remove it from `$script:PinBlockedImages`.

- **Permanent fix (opt-in pinning):** Startup pinning is now **opt-in** via
  `+alias = exe` in `games/games.txt`, and `@auto` is commented out in
  `games/games.example.txt`. Plain `alias = exe` entries only configure
  launching/stopping and never trigger the watcher or backup pin, preventing
  the same class of bug on future games (e.g. Elden Ring, Dark Souls, etc.).
  `$script:PinBlockedImages = @('sekiro.exe')` remains as defense-in-depth in
  case someone explicitly opts in with `+sekiro` or enables `@auto`.

## Verification

```text
> game.cmd check sekiro
skip: startup pin breaks this game -- C:\Games\Sekiro Shadows Die Twice\sekiro.exe (alias: sekiro)

> game.cmd pin status
  GTA5.exe
  GTA5_Enhanced.exe
  sekiro.exe
  never pinned: sekiro.exe
Watcher: running (pid 9860)

> tests\test_game_startup_pin.cmd
Passed window, load, plateau and timeout checks
Passed single config parsing, common folder discovery and auto-generation
Passed matching, alias expansion, startup-pin block list and error propagation
Passed new-game detection, helper exclusion and parent/child mask restoration
Passed live reload and shutdown restoration
Passed game.cmd stop/close/kill and common-folder fallback checks
```

After reinstalling the watcher with `game.cmd pin`, `game.cmd sekiro` started
pid 8072 with affinity `255` from the first sample (no `pinned sekiro` log
entry) and stayed at the title screen until closed, instead of being pinned
for 20–40 s.
