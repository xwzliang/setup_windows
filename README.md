# setup_windows

Run `.\setup_windows.cmd` in PowerShell or Command Prompt to install Scoop
and its apps, global agent instructions, and the default keyboard shortcuts.
Setup installs Git with Scoop if needed.

Use the `.cmd` entry points for all setup tasks. They run any required
PowerShell scripts for you.

| Command | Purpose |
| --- | --- |
| `.\scoop_install.cmd` | Install Scoop, Git, and the configured apps. |
| `.\install_dotfiles.cmd` | Install and verify global agent instructions. Requires Git. |
| `.\keyboard_setup.cmd` | Start the default AutoHotkey layout and add a startup shortcut. |
| `.\keyboard_setup.cmd mac` | Set up the Mac keyboard layout instead. |
| `.\enable_wsl.cmd` | Enable the optional WSL feature from an administrator terminal. Restart if prompted. |
| `.\game.cmd gtav` | Start a game by alias (default action is `start`; also works for `gtave` or any alias you add). |
| `.\game.cmd list` | List configured game aliases, resolved paths, and whether they are found. |
| `.\game.cmd install gtav` | Set up the startup-pin watcher, centring autostart, and desktop launcher for an alias. |
| `.\game.cmd status gtav` | Check installed setup and watcher status for an alias. |
| `.\game.cmd remove gtav` | Remove the desktop launcher and centring autostart for an alias. |
| `.\game.cmd check gtav` | Preview the startup-pin matching rule for an alias or executable path. |
| `.\game_startup_pin.cmd` | Start the game watcher now and at login. Run again after updating its code. |
| `.\game_startup_pin.cmd check gtav` | Preview the matching rule using an alias (`gtav`, `gtave`) or a full executable path. |
| `.\game_startup_pin.cmd status` | Show the watch list and whether the watcher is running. |
| `.\game_startup_pin.cmd remove` | Stop the watcher and delete its logon autostart. |
| `.\gta_v_setup.cmd` | Legacy wrapper defaulting to `install gtave` (also accepts `gtav`, `status`, `start`, `remove`). |

To add a game, edit [game_startup_pin/program_aliases.json](game_startup_pin/program_aliases.json).
An entry can be just a folder name under `C:\Games`, a full path to a folder or
`.exe`, or an object for custom overrides (as used by `gtav` and `gtave`):

```json
{
  "hades": "Hades",
  "elden": "D:\\SteamLibrary\\steamapps\\common\\ELDEN RING\\Game\\eldenring.exe"
}
```

For folder entries, the launcher automatically skips installers, crash handlers,
and helper executables when picking the game `.exe`. Aliases also work in
`pinned_games.txt` (including `!alias` exclusions).

Supporting scripts and config files are grouped under `game_startup_pin/`,
`gta_v/`, `keyboard/`, `docs/`, and `tests/`.

## Games that hang during startup

Run `.\game_startup_pin.cmd` once, then start games normally. The watcher
temporarily limits a newly detected game to one of its allowed logical CPUs.
It restores the original CPU allocation after the game window appears and
loading settles, on timeout, or when you stop or reinstall the watcher.
It leaves already-running games alone.

The default `@auto` rule covers `C:\Games`, `C:\games` and the equivalent
folder on any drive, including subfolders. It also recognizes Steam
(`steamapps\common`, including network libraries), Epic Games, GOG Games,
XboxGames, EA Games, Origin Games and Ubisoft Game Launcher game folders.
Common launchers, installers, crash reporters and anti-cheat helpers are
skipped. Matching uses the running executable's path, so it needs no library
scan or shortcut changes.

Edit [game_startup_pin/pinned_games.txt](game_startup_pin/pinned_games.txt) to adjust the rules. Changes apply
to new launches within about one second. Exclusions such as `!Example.exe`
take priority over explicit names or path patterns, then automatic detection.
Comment out `@auto` to use only explicit rules. Use `check` to preview a path
and `status` to see recent activity.

Folder matching is a heuristic. Some games start more slowly on one CPU or
hang before the watcher sees them. The watcher checks new process IDs about
every 40 ms and cannot change protected or elevated processes it cannot open.
See [the watcher notes](docs/gta-v-enhanced-startup-hang.md#fix) for timing
and limitations. Run `.\tests\test_game_startup_pin.cmd` to test with temporary
processes on a machine with at least two available logical CPUs.

`.\gta_v_setup.cmd` additionally installs the GTA V Enhanced centred launcher
(`GTA V (Centered).vbs` on the desktop, which snapshots settings and saves
before each start) and a watcher that keeps the game window centred on the
primary monitor. Findings, diagnosis and test results are in
[docs/gta-v-enhanced-startup-hang.md](docs/gta-v-enhanced-startup-hang.md).

## Agent instructions

`.\install_dotfiles.cmd` clones [xwzliang/dotfiles](https://github.com/xwzliang/dotfiles)
into `~/git/dotfiles` if missing and reuses an existing checkout without
pulling changes. It runs the repository's `install.ps1` for all supported
agents, then checks that `~/.codex/AGENTS.md` matches the shared and
Codex-specific instructions.

## PowerShell execution policy

The batch scripts start Windows PowerShell with `-ExecutionPolicy RemoteSigned`
when installing Scoop or running the dotfiles installer. The setting lasts
only for that process. Starting a script from CMD alone does not change
PowerShell's execution policy.

If scripts are still blocked, check `Get-ExecutionPolicy -List`.
A policy set by your organization under
`MachinePolicy` or `UserPolicy` takes precedence.
