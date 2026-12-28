# Run through test_setup.cmd. All installations, launches and shortcuts use temporary fixtures.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent

# Check the actual scripts when Scoop's v2 interpreter is available. /Validate
# parses the files without starting a second layout or installing anything.
$scoopRoot = if ($env:SCOOP) { $env:SCOOP } else { "$HOME\scoop" }
$interpreter = "$scoopRoot\apps\autohotkey\current\v2\AutoHotkey32.exe"
if (Test-Path -LiteralPath $interpreter -PathType Leaf) {
    foreach ($map in Get-ChildItem -LiteralPath "$repo\keyboard" -Filter 'keyboard_setup*.ahk') {
        & $interpreter /ErrorStdOut /Validate $map.FullName | Out-Host
        if ($LASTEXITCODE) { throw "AutoHotkey validation failed for $map" }
    }
    Write-Host 'Passed AutoHotkey layout validation'
}

$root = Join-Path $env:TEMP ("Windows setup " + [guid]::NewGuid())
$bin = Join-Path $root 'bin'
$startup = Join-Path $root 'Startup'
$env:SCOOP = Join-Path $root 'custom scoop'
$shims = Join-Path $env:SCOOP 'shims'
$env:ProgramFiles = $root
$env:LOCALAPPDATA = $root
$env:PATH = "$bin;$env:SystemRoot\System32;$PSHOME"
$env:Calls = Join-Path $root 'calls.txt'
$env:Launches = Join-Path $root 'launches.txt'
$dotfiles = Join-Path $root 'git\dotfiles'

function Assert-Setup($condition, $message) {
    if (!$condition) { throw $message }
}

function Invoke-Entry([string]$Name, [string[]]$Arguments, [switch]$ExpectFailure, [string]$Answer = '') {
    $ErrorActionPreference = 'Continue'
    $output = $Answer | & "$repo\$Name.cmd" @Arguments 2>&1 | Out-String
    if (($LASTEXITCODE -ne 0) -ne $ExpectFailure.IsPresent) {
        throw "$Name $Arguments exited $LASTEXITCODE. $output"
    }
    return $output
}

function Assert-Layout($file) {
    $map = Join-Path $repo "keyboard\$file"
    $link = Join-Path $startup "$file.lnk"
    Assert-Setup (Test-Path -LiteralPath $link) "Missing $link"
    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
    Assert-Setup ($shortcut.TargetPath -eq "$shims\autohotkey.exe") 'Incorrect interpreter'
    Assert-Setup ($shortcut.Arguments -eq ('"' + $map + '"')) 'Incorrect shortcut arguments'
    for ($i = 0; $i -lt 50; $i++) {
        if ((Test-Path $env:Launches) -and (Get-Content $env:Launches) -contains $map) { return }
        Start-Sleep -Milliseconds 50
    }
    throw "Did not launch $map"
}

New-Item -ItemType Directory -Path $bin, $shims, $startup, "$dotfiles\.git" -Force | Out-Null
Push-Location -LiteralPath $root
try {
    $source = @'
using System;
using System.IO;
class Fixture {
    public static void Main(string[] args) {
        if (args.Length == 2 && args[0] == "/ErrorStdOut") {
            if (Environment.GetEnvironmentVariable("FakeLaunch") == "fail") Environment.Exit(17);
            File.AppendAllText(Environment.GetEnvironmentVariable("Launches"), args[1] + Environment.NewLine);
        } else {
            Console.WriteLine("https://github.com/xwzliang/dotfiles.git");
        }
    }
}
'@
    Add-Type -TypeDefinition $source -OutputAssembly "$bin\fixture.exe" -OutputType ConsoleApplication
    @'
@echo off
echo %*>>"%Calls%"
if "%~1"=="bucket" mkdir "%SCOOP%\buckets\%~3"
if "%~2"=="git" copy /y "%~dp0fixture.exe" "%SCOOP%\shims\git.exe" >nul
if "%~2"=="autohotkey" (
    if "%FakeInstall%"=="fail" exit /b 42
    if "%FakeInstall%"=="empty" exit /b 0
    copy /y "%~dp0fixture.exe" "%SCOOP%\shims\autohotkey.exe" >nul
)
if "%~1"=="install" mkdir "%SCOOP%\apps\%~2\current"
exit /b 0
'@ | Set-Content -Encoding Ascii "$bin\scoop.cmd"
    @'
param($Command, $HomeDirectory)
if ($Command -eq 'status') { "[OK] $HomeDirectory\.codex\AGENTS.md" }
else { 'dotfiles' | Add-Content $env:Calls }
'@ | Set-Content -Encoding Ascii "$dotfiles\install.ps1"

    $env:PSExecutionPolicyPreference = 'Restricted'
    Assert-Setup ((Get-ExecutionPolicy) -eq 'Restricted') 'Expected a restricted parent'
    $list = Invoke-Entry setup list
    Assert-Setup ($list -match 'keyboard' -and $list -match 'workstation') 'Missing package'
    $preview = Invoke-Entry setup @('setup', 'workstation')
    Assert-Setup ($preview -match 'autohotkey' -and $preview -match 'Configure dotfiles') 'Incomplete preview'
    Assert-Setup ($preview -match 'Layout=win' -and $preview -notmatch 'Choose a keyboard') 'Incorrect preview default'
    $preview = Invoke-Entry setup @('setup', 'keyboard', 'alt')
    Assert-Setup ($preview -match 'Layout=alt') 'Missing Alt layout preview'
    $preview = Invoke-Entry setup @('show', 'keyboard', 'default')
    Assert-Setup ($preview -match 'Layout=win') 'Default alias should match Enter'
    $null = Invoke-Entry keyboard_setup @('-StartupDirectory', $startup) -Answer '4' -ExpectFailure
    $null = Invoke-Entry setup @('install', 'unknown', '-Apply') -ExpectFailure
    $null = Invoke-Entry keyboard_setup invalid -ExpectFailure
    $null = Invoke-Entry setup @('configure', 'keyboard', '-Apply', '-StartupDirectory', $startup) -ExpectFailure
    Assert-Setup (!(Test-Path $env:Calls)) 'Unexpected install'
    Write-Host 'Passed previews, argument validation and configure-only checks'

    foreach ($mode in 'fail', 'empty') {
        $env:FakeInstall = $mode
        $result = Invoke-Entry keyboard_setup @('-StartupDirectory', $startup) -ExpectFailure
        $reason = if ($mode -eq 'fail') { 'exit 42' } else { 'still missing' }
        Assert-Setup ($result -match $reason) "Mode $mode, calls $(Get-Content $env:Calls): $result"
        Assert-Setup (!(Get-ChildItem $startup) -and !(Test-Path $env:Launches)) 'Configured after install failure'
    }
    Write-Host 'Passed failed install and missing executable checks'

    $env:FakeInstall = 'success'
    $env:FakeLaunch = 'success'
    $menu = Invoke-Entry keyboard_setup @('-StartupDirectory', $startup) -Answer '2'
    Assert-Setup ($menu -match 'Choose a keyboard' -and $menu -match 'Layout=alt') 'Alt selection failed'
    Assert-Layout 'keyboard_setup.ahk'
    $env:FakeLaunch = 'fail'
    $result = Invoke-Entry keyboard_setup @('mac', '-StartupDirectory', $startup) -ExpectFailure
    Assert-Setup ($result -match 'exit 17' -and !(Test-Path "$startup\*mac*.lnk")) 'Failed launch saved a shortcut'
    Assert-Layout 'keyboard_setup.ahk'
    $env:FakeLaunch = 'success'
    $null = Invoke-Entry keyboard_setup @('-StartupDirectory', $startup) -Answer 'mac'
    Assert-Layout 'keyboard_setup_mac_keyboard.ahk'
    Assert-Setup (!(Test-Path "$startup\keyboard_setup.ahk.lnk")) 'Alt layout still enabled at login'

    $shell = New-Object -ComObject WScript.Shell
    $legacy = $shell.CreateShortcut("$startup\keyboard_setup_mac_keyboard.ahk.lnk")
    $legacy.TargetPath = "$repo\keyboard\keyboard_setup_mac_keyboard.ahk"
    $legacy.Arguments = ''
    $legacy.Save()
    $other = $shell.CreateShortcut("$startup\keyboard_setup.ahk.lnk")
    $other.TargetPath = "$bin\fixture.exe"
    $other.Save()
    $direct = Invoke-Entry keyboard_setup @('win', '-StartupDirectory', $startup) -Answer '2'
    Assert-Setup ($direct -notmatch 'Choose a keyboard') 'Explicit layout prompted'
    Assert-Layout 'keyboard_setup_win.ahk'
    Assert-Setup (!(Test-Path "$startup\*mac*.lnk")) 'Legacy layout still enabled at login'
    Assert-Setup (Test-Path "$startup\keyboard_setup.ahk.lnk") 'Unrelated shortcut removed'
    $null = Invoke-Entry scoop_install keyboard
    $calls = (Get-Content $env:Calls) -join ','
    $expected = 'install git,bucket add extras,install autohotkey,install autohotkey,install autohotkey'
    Assert-Setup ($calls -eq $expected) "Unexpected Scoop calls: $calls"
    Write-Host 'Passed targeted install, shim reuse and layout switching'

    $null = Invoke-Entry scoop_install unknown -ExpectFailure
    $null = Invoke-Entry setup_windows @('-Layout', 'unknown') -ExpectFailure
    $null = Invoke-Entry install_dotfiles @('-HomeDirectory', $root, '-Layout', 'mac') -ExpectFailure
    $null = Invoke-Entry scoop_install
    $calls = Get-Content $env:Calls
    Assert-Setup ($calls -contains 'install emacs' -and $calls -notcontains 'dotfiles') 'Incorrect install scope'
    $installCount = $calls.Count
    $null = Invoke-Entry install_dotfiles @('-HomeDirectory', $root)
    $menu = Invoke-Entry setup_windows @('-HomeDirectory', $root, '-StartupDirectory', $startup)
    Assert-Setup ($menu -match 'Choose a keyboard' -and $menu -match 'Layout=win') 'Workstation default failed'
    Assert-Layout 'keyboard_setup_win.ahk'
    $direct = Invoke-Entry keyboard_setup @('alt', '-StartupDirectory', $startup)
    Assert-Setup ($direct -notmatch 'Choose a keyboard') 'Explicit Alt layout prompted'
    Assert-Layout 'keyboard_setup.ahk'
    Assert-Setup (!(Test-Path "$startup\keyboard_setup_win.ahk.lnk")) 'Win layout still enabled at login'
    $calls = Get-Content $env:Calls
    Assert-Setup ($calls.Count -eq $installCount + 2) 'Reinstalled existing workstation apps'
    Assert-Setup (@($calls -eq 'dotfiles').Count -eq 2) 'Expected both dotfiles runs'
    Assert-Setup ($calls[-1] -eq 'dotfiles') 'Unexpected workstation configuration order'
    Write-Host 'Passed workstation and dotfiles checks'

    # Use an empty Scoop root and an interpreter already on PATH.
    $env:SCOOP = Join-Path $root 'unused scoop'
    Copy-Item -LiteralPath "$bin\fixture.exe" -Destination "$bin\AutoHotkey.exe"
    $menu = Invoke-Entry keyboard_setup @('-StartupDirectory', $startup)
    Assert-Setup ($menu -match 'Layout=win') 'Keyboard default failed'
    Assert-Setup ((Get-Content $env:Calls).Count -eq $calls.Count) 'Unexpected Scoop calls for PATH install'
    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut("$startup\keyboard_setup_win.ahk.lnk")
    Assert-Setup ($shortcut.TargetPath -eq "$bin\AutoHotkey.exe") 'Expected interpreter from PATH'
    Assert-Setup ((Get-ExecutionPolicy) -eq 'Restricted') 'Parent policy changed'
    Write-Host 'Passed PATH and restricted policy checks'
} finally {
    Pop-Location
    if ((Split-Path $root -Parent) -eq $env:TEMP -and (Split-Path $root -Leaf) -like 'Windows setup *') {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
