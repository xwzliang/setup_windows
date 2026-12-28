param(
    [ValidateSet('default', 'mac')][string]$Layout = 'default',
    [string]$StartupDirectory = [Environment]::GetFolderPath('Startup')
)
$ErrorActionPreference = 'Stop'

$exe = Find-AutoHotkey
if (!$exe) { throw 'AutoHotkey.exe not found. Run keyboard_setup.cmd to install it.' }

$name = if ($Layout -eq 'mac') { 'keyboard_setup_mac_keyboard.ahk' } else { 'keyboard_setup.ahk' }
$keymap = (Get-Item -LiteralPath "$PSScriptRoot\..\..\keyboard\$name").FullName
$link = Join-Path $StartupDirectory "$name.lnk"
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
$shortcut.TargetPath = $exe
$shortcut.Arguments = '"' + $keymap + '"'

# A running layout stays resident. Catch immediate interpreter errors without
# waiting for the user to exit AutoHotkey.
$process = Start-Process -FilePath $exe -ArgumentList $shortcut.Arguments -PassThru
if ($process.WaitForExit(500) -and $process.ExitCode -ne 0) {
    throw "AutoHotkey failed to start $name (exit $($process.ExitCode))."
}
$shortcut.Save()
Write-Output "Started $name and saved $link"
