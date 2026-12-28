param(
    [ValidateSet('default', 'mac', 'win')][string]$Layout = 'default',
    [string]$StartupDirectory = [Environment]::GetFolderPath('Startup')
)
$ErrorActionPreference = 'Stop'

$exe = Find-AutoHotkey
if (!$exe) { throw 'AutoHotkey.exe not found. Run keyboard_setup.cmd to install it.' }

$layouts = @{
    default = 'keyboard_setup.ahk'
    mac = 'keyboard_setup_mac_keyboard.ahk'
    win = 'keyboard_setup_win.ahk'
}
$name = $layouts[$Layout]
$keymap = (Get-Item -LiteralPath "$PSScriptRoot\..\..\keyboard\$name").FullName
$link = Join-Path $StartupDirectory "$name.lnk"
$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($link)
$shortcut.TargetPath = $exe
$shortcut.Arguments = '"' + $keymap + '"'

# A running layout stays resident. Catch immediate interpreter errors without
# waiting for the user to exit AutoHotkey.
$process = Start-Process -FilePath $exe -ArgumentList '/ErrorStdOut', $shortcut.Arguments -PassThru
if ($process.WaitForExit(500) -and $process.ExitCode -ne 0) {
    throw "AutoHotkey failed to start $name (exit $($process.ExitCode))."
}
$shortcut.Save()

# Retire only shortcuts for other layouts from this checkout. Older versions
# targeted the .ahk file directly instead of passing it to the interpreter.
foreach ($other in $layouts.Values) {
    if ($other -eq $name) { continue }
    $oldLink = Join-Path $StartupDirectory "$other.lnk"
    if (!(Test-Path -LiteralPath $oldLink -PathType Leaf)) { continue }
    $old = $shell.CreateShortcut($oldLink)
    $oldMap = Join-Path (Split-Path $keymap -Parent) $other
    if ($old.TargetPath -eq $oldMap -or
        ((Split-Path $old.TargetPath -Leaf) -like 'AutoHotkey*.exe' -and $old.Arguments.Trim('"') -eq $oldMap)) {
        Remove-Item -LiteralPath $oldLink
    }
}
Write-Output "Started $name and saved $link"
