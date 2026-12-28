# setup_windows

Run `.\setup_windows.cmd` in PowerShell or Command Prompt to install Scoop
and its apps, global agent instructions, and the default keyboard shortcuts.
Setup installs Git with Scoop if needed.

| Command | Purpose |
| --- | --- |
| `.\scoop_install.cmd` | Install Scoop, Git, and the configured apps. |
| `.\install_dotfiles.cmd` | Install and verify global agent instructions. Requires Git. |
| `.\keyboard_setup.cmd` | Start the default AutoHotkey layout and add a startup shortcut. |
| `.\keyboard_setup.cmd mac` | Set up the Mac keyboard layout instead. |
| `.\enable_wsl.cmd` | Enable the optional WSL feature from an administrator terminal. Restart if prompted. |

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

To check the installed files directly from PowerShell without changing them,
run the same installer in status mode:

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "$HOME\git\dotfiles\install.ps1" status
```

If scripts are still blocked, check `Get-ExecutionPolicy -List`.
A policy set by your organization under
`MachinePolicy` or `UserPolicy` takes precedence.
