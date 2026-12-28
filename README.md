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
| `.\game_startup_pin.cmd` | Install the logon startup-pin watcher for the games listed in `pinned_games.txt` and start it now. |
| `.\game_startup_pin.cmd status` | Show the watch list and whether the watcher is running. |
| `.\game_startup_pin.cmd remove` | Stop the watcher and delete its logon autostart. |
| `.\gta_v_setup.cmd` | Set up the GTA V Enhanced centred launcher, centring watcher and startup-pin rule. |
| `.\gta_v_setup.cmd remove` | Remove the GTA V desktop launcher and centring autostart. |

## Game startup hang (GTA V Enhanced)

Some games deadlock during startup when their threads race across CPU cores.
`.\game_startup_pin.cmd` installs a logon watcher that pins every game listed
in `pinned_games.txt` to CPU 0 while it starts and releases it to all cores
once its window is visible. It works however the game is launched (desktop
shortcut, Steam, launcher). To protect another game, add its main exe name to
`pinned_games.txt`.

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
