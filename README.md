# setup_windows

## Find a setup task

Use `.\setup.cmd list` to browse the catalog, `.\setup.cmd search TERM`
to find a feature, and `.\setup.cmd show NAME` for command examples.

```powershell
.\setup.cmd search ctrl
.\setup.cmd search "computer name"
.\setup.cmd search emacs
.\setup.cmd search "pin status"
.\setup.cmd show game
```

Search matches text anywhere in a package manifest, including descriptions,
app names, aliases, source paths and examples. It ignores case and treats
wildcards literally. Append `-Json` to `list` or `search` for a JSON array.
Search returns exit code 1 when there are no matches.

Commands through `setup.cmd` preview changes until you add `-Apply`.
Search and previews run locally without installing anything.

## Install one Scoop app

Use `.\setup.cmd search scoop` to find the available packages. For example,
to inspect and install Emacs alone, run

```powershell
.\setup.cmd search editor
.\setup.cmd show emacs
.\setup.cmd install emacs
.\setup.cmd install emacs -Apply
```

| Scoop bucket | Package names |
| --- | --- |
| Main | `7zip`, `cmder`, `cygwin`, `git`, `make` |
| Extras | `autohotkey`, `emacs`, `sharpkeys`, `win-vind`, `windows-terminal` |

Setup bootstraps Scoop when needed. Adding the Extras bucket also
requires Git. Installing `autohotkey` alone leaves your keyboard layout
unchanged. Installing `git` alone leaves your dotfiles unchanged.
Use `.\setup.cmd install workstation -Apply` for the complete app set.

## Choose a keyboard layout

Run `.\keyboard_setup.cmd` in PowerShell or Command Prompt to choose a
keyboard layout. Press **Enter** for the Windows/Ctrl swap, or type a
number or name. To skip the prompt, use the command in the last column.

| Choice | What changes | Direct command |
| --- | --- | --- |
| 1. `win` (default) | Swap both Windows keys with Ctrl. | `.\keyboard_setup.cmd win` |
| 2. `alt` | Swap Alt and Ctrl. | `.\keyboard_setup.cmd alt` |
| 3. `mac` | Swap Command and Ctrl on an Apple keyboard and map Caps Lock to Escape. | `.\keyboard_setup.cmd mac` |

With `win`, Win+C copies, Win+V pastes and Win+Z undoes. Ctrl+E opens
File Explorer. Alt and Caps Lock are unchanged. This swap applies
system-wide. Shortcuts that use different letters on macOS and Windows
still follow the Windows application's rules.

Switching layouts replaces the active mapping and its Startup shortcut
for this checkout. The layouts use AutoHotkey v2. Setup looks on PATH,
in Scoop and in standard installation folders. If AutoHotkey is missing,
setup installs it and any required Scoop, Git and Extras dependencies.

For the full workstation, run `.\setup_windows.cmd`. It offers the same
choice before installing desktop apps, global agent instructions,
`~/.gitconfig`, and keyboard shortcuts. Pass a layout name for unattended setup, for example
`.\setup_windows.cmd alt`. With closed input, setup uses `win`.

## Rename this PC

Run `.\rename_hostname.cmd` to see the active hostname and any name pending
a restart. Workstation setup leaves the hostname alone.

| Task | Command |
| --- | --- |
| Preview a new name | `.\rename_hostname.cmd DEV-PC` |
| Apply from PowerShell or Command Prompt | `.\rename_hostname.cmd DEV-PC -Apply` |
| Preview through the package manager | `.\setup.cmd configure hostname -Hostname DEV-PC` |

Replace `DEV-PC` with the name you want. Use 1–15 ASCII letters, digits
or internal hyphens. The name cannot be all digits. The 15-character
limit keeps the name compatible with [Windows NetBIOS naming rules](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/naming-conventions-for-computer-domain-site-ou).

Run the apply command from a regular terminal. Approve the Windows User
Account Control prompt or supply administrator credentials if asked.
Only the rename runs elevated. Previews, unchanged names and already
elevated sessions require no prompt.

Restart Windows when convenient to activate the new name. Setup never
restarts the PC. Repeating the same name is safe. If a different rename
is already pending, restart before requesting another. This command
targets the local PC and does not supply [domain credentials](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/rename-computer?view=powershell-5.1#-domaincredential).

## Enable SSH server

Use `.\setup.cmd` to install and configure Windows OpenSSH Server for local
network SSH and SFTP access. Workstation setup leaves OpenSSH Server alone.

| Task | Command |
| --- | --- |
| Search for the package | `.\setup.cmd search ssh` |
| Preview install only | `.\setup.cmd install openssh` |
| Install and configure server | `.\setup.cmd setup openssh -Apply` |
| Install, configure, and authorize a key | `.\setup.cmd setup openssh -PublicKeyPath C:\Keys\mac.pub -Apply` |
| Authorize another key later | `.\setup.cmd configure openssh -PublicKeyPath C:\Keys\linux.pub -Apply` |

Run these commands from a regular terminal. Approve the Windows User
Account Control prompt if asked. Only the server installation, firewall,
`sshd_config`, host key ACLs, and service startup run elevated. Client
`.pub` files are validated and added to the original user's
`%USERPROFILE%\.ssh\authorized_keys` without reading them as administrator.
Setup preserves password authentication settings, scopes inbound TCP 22
to `LocalSubnet` on the single active IPv4 LAN interface, and places a
per-user `Match User <account>` block ahead of `Match Group administrators`
so `.ssh\authorized_keys` works for local administrator accounts too.

When Git for Windows (`C:\Program Files\Git\bin\bash.exe`) is installed
and no custom `DefaultShell` is set, setup also sets
`HKLM:\SOFTWARE\OpenSSH\DefaultShell` to Git Bash (`-c`). That lets
standard `ssh-copy-id <user>@<hostname>.local` from Linux or macOS work
directly instead of failing under `cmd.exe` (which exits 0 and writes a
stray `%USERPROFILE%\${AUTH_KEY_FILE}` file). Interactive SSH sessions
then open Git Bash; remove `HKLM:\SOFTWARE\OpenSSH\DefaultShell` to
revert to `cmd.exe`.

Once enabled, connect from the same LAN with
`ssh <user>@<hostname>.local`. Windows 10 and 11 advertise `.local` names
via mDNS (`mDNS (UDP-In)`/`(UDP-Out)` firewall rules) without installing
Bonjour. If a Linux client cannot resolve `.local`, install/enable Avahi
with `nss-mdns`.

If Git for Windows is not installed (or you keep `cmd.exe` as
`DefaultShell`), copy the `.pub` file over `scp` and pass it to
`.\setup.cmd configure openssh -PublicKeyPath <path> -Apply`, or append
the key line directly to `%USERPROFILE%\.ssh\authorized_keys`.

## Other commands

The commands in the table apply changes immediately.

| Command | Purpose |
| --- | --- |
| `.\scoop_install.cmd` | Install Scoop, Git, and the configured apps. |
| `.\scoop_install.cmd emacs` | Install one app immediately. Replace `emacs` with any package name above. |
| `.\scoop_install.cmd keyboard` | Install AutoHotkey and its dependencies without changing keyboard shortcuts. |
| `.\install_dotfiles.cmd` | Install and verify global agent instructions and `~/.gitconfig`. Requires Git. |
| `.\enable_wsl.cmd` | Enable the optional WSL feature from an administrator terminal. Restart if prompted. |
| `.\game.cmd gtav` | Start a game by alias (default action is `start`; also works for `gtave` or any alias you add). |
| `.\game.cmd list` | List configured game aliases, resolved paths, and whether they are found. |
| `.\game.cmd install gtav` | Set up the startup-pin watcher, centring autostart, and desktop launcher for an alias. |
| `.\game.cmd status gtav` | Check installed setup and watcher status for an alias. |
| `.\game.cmd remove gtav` | Remove the desktop launcher and centring autostart for an alias. |
| `.\game.cmd check gtav` | Preview the startup-pin matching rule for an alias (`gtav`, `gtave`) or a full executable path. |
| `.\game.cmd pin` | Install/start the global startup-pin watcher now and at login (run again after updating its code). |
| `.\game.cmd pin status` | Show the watch list and whether the global watcher is running. |
| `.\game.cmd pin remove` | Stop the global watcher and delete its logon autostart. |

## Preview and run packages

`.\setup.cmd` follows the [setup_lnx_unx](https://github.com/xwzliang/setup_lnx_unx)
package model. List the packages, inspect a plan, or run installation and
configuration separately. Actions preview by default without contacting
Scoop, downloading files or changing settings.

```powershell
.\setup.cmd list
.\setup.cmd show workstation
.\setup.cmd setup keyboard mac
.\setup.cmd install keyboard -Apply
.\setup.cmd configure keyboard mac -Apply
.\setup.cmd setup workstation -Apply
.\setup.cmd run game list -Apply
.\setup.cmd run game check "C:\Games\Example\Example.exe"
.\setup.cmd run wsl
```

`install` ensures the required apps are available. `configure` assumes
they are already installed. `setup` runs both phases in order and stops
on failure. Use `-HomeDirectory PATH` to override the dotfiles home or
`-StartupDirectory PATH` to save keyboard shortcuts in an existing folder.

Use `run` for standalone workflows. `.\setup.cmd run game` accepts the
arguments documented for `game.cmd`, including `pin status` and `list`.
For example, `.\setup.cmd run game gtav -Apply` starts the game. To enable
Windows Subsystem for Linux, run `.\setup.cmd run wsl -Apply` from an
administrator terminal. Neither workflow runs during workstation setup.

Each folder under [packages/](packages/) has a `package.json` manifest.
Give each Scoop app its own manifest with a bucket-qualified `install`
entry such as `["extras/emacs"]`. Use `includes` to reuse packages and
`configure` for a script in the package folder.
Use `run` for a dedicated root command and set `arguments` to true
if it expects arguments. Include searchable aliases, keywords, source
paths and `setup.cmd` examples in the manifest.
The [workstation profile](packages/workstation/package.json)
includes the desktop apps, dotfiles (which includes Git) and keyboard
(which includes AutoHotkey). Edit that profile to change
the full install. Shared planning and Scoop logic live under
[setup_tool/](setup_tool/). Layouts stay in [keyboard/](keyboard/) so
existing shortcuts keep working.

Run `.\tests\test_setup.cmd` for offline tests with temporary apps,
shortcuts and a test dotfiles checkout.

## Game configuration

Copy [games/games.example.txt](games/games.example.txt) to `games/games.txt`
(ignored by git) and list one game per line as `alias = exe`. An entry can be
just a filename in common game folders, a folder name, or a full path to an
`.exe` or folder:

```ini
+gtav = GTA5.exe
+gtave = GTA5_Enhanced.exe
sekiro = sekiro.exe
elden = D:\SteamLibrary\steamapps\common\ELDEN RING\Game\eldenring.exe
# !mytool = C:\Games\My Tools\Tool.exe
```

Plain `alias = exe` entries are for launching/stopping only and are **not**
CPU-pinned during startup. Prefix with `+` (such as `+gtav` and `+gtave`) to
opt in to the startup-pin workaround only for games that hang on startup.

`games/generated/program_aliases.json` and `games/generated/pinned_games.txt`
(also ignored by git) are generated automatically whenever `game.cmd` runs, or
explicitly with `.\game.cmd sync` (`.\setup.cmd run game sync -Apply`). For
folder entries, the launcher automatically skips installers, crash handlers,
and helper executables when picking the game `.exe`.

To close a running game (for example if the Windows key is unresponsive or a
display mode is broken), run `.\game.cmd stop <alias>` or
`.\game.cmd close <alias>` (`.\setup.cmd run game stop <alias> -Apply`).
`stop`/`close` asks the game window to close cleanly first and force-stops it
after 3 seconds if it is still running; `.\game.cmd kill <alias>` force-stops
immediately. Omitting the alias searches `games/games.txt` first and then
falls back to running game executables in common game folders (skipping
launchers and helpers). If the game is running elevated, `stop` requests
administrator approval via UAC.

## Games that hang during startup

Run `.\game.cmd pin` once to watch games launched from any shortcut or store
(starting a game via `.\game.cmd <alias>` also installs and starts it
automatically if missing). The watcher
temporarily limits a newly detected game to one of its allowed logical CPUs.
It restores the original CPU allocation after the game window appears and
loading settles, on timeout, or when you stop or reinstall the watcher.
It leaves already-running games alone.

The startup-pin watcher is **opt-in** by default so games that size their
worker pools from the visible CPU count at startup (like Sekiro or other
multi-threaded engines) are never silently pinned or broken. Only entries
prefixed with `+` in `games/games.txt` (or bare exe/path patterns) are pinned.
If you explicitly add `@auto`, it covers `C:\Games`, `C:\games` and the
equivalent folder on any drive, including subfolders, plus Steam
(`steamapps\common`, including network libraries), Epic Games, GOG Games,
XboxGames, EA Games, Origin Games and Ubisoft Game Launcher game folders.
Common launchers, installers, crash reporters and anti-cheat helpers are
skipped. Matching uses the running executable's path, so it needs no library
scan or shortcut changes.

Edit `games/games.txt` to adjust the rules. Changes regenerate the derived
files and apply to new launches within about one second. Exclusions such as
`!alias = Game.exe` or `!Example.exe` take priority over explicit rules, then
optional `@auto`. Use `check` to preview a path and `status` to see recent
activity.

As defense-in-depth, `sekiro.exe` is also on a built-in never-pin list
(`games/GameAliases.ps1`) because pinning its startup makes it crash at the end
of the opening movie. The list wins over `+sekiro`, `games.txt`, the launcher's
backup pin and `@auto`; `game.cmd check sekiro` and `game.cmd status sekiro`
show the skip. See
[docs/sekiro-startup-pin-crash.md](docs/sekiro-startup-pin-crash.md).

Folder matching is a heuristic. Some games start more slowly on one CPU or
hang before the watcher sees them. The watcher checks new process IDs about
every 40 ms and cannot change protected or elevated processes it cannot open.
See [the watcher notes](docs/gta-v-enhanced-startup-hang.md#fix) for timing
and limitations. Run `.\tests\test_game_startup_pin.cmd` to test with temporary
processes on a machine with at least two available logical CPUs.

`.\game.cmd install gtave` additionally installs the GTA V Enhanced centred launcher
(`GTA V (Centered).vbs` on the desktop, which snapshots settings and saves
before each start) and a watcher that keeps the game window centred on the
primary monitor. Findings, diagnosis and test results are in
[docs/gta-v-enhanced-startup-hang.md](docs/gta-v-enhanced-startup-hang.md).

## Agent instructions and Git config

`.\install_dotfiles.cmd` clones [xwzliang/dotfiles](https://github.com/xwzliang/dotfiles)
into `~/git/dotfiles` if missing and reuses an existing checkout without
pulling changes. It runs the repository's `install.cmd` for all supported
agents and `~/.gitconfig`, then checks that `~/.codex/AGENTS.md` and
`~/.gitconfig` match the repository sources.

## PowerShell execution policy

The batch scripts start Windows PowerShell with `-ExecutionPolicy RemoteSigned`
when installing Scoop or running the dotfiles installer. The setting lasts
only for that process. Starting a script from CMD alone does not change
PowerShell's execution policy.

If scripts are still blocked, check `Get-ExecutionPolicy -List`.
A policy set by your organization under
`MachinePolicy` or `UserPolicy` takes precedence.
