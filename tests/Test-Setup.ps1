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

function Test-Catalog {
    $catalog = Invoke-Entry setup @('list', '-Json')
    $items = $catalog | ConvertFrom-Json
    foreach ($cmd in Get-ChildItem -LiteralPath $repo -Filter '*.cmd' -File) {
        if ($cmd.Name -ne 'setup.cmd') {
            Assert-Setup ($catalog.Contains($cmd.Name)) "Missing setup integration for $($cmd.Name)"
        }
    }
    foreach ($item in $items) {
        $matches = Invoke-Entry setup @('search', $item.name, '-Json') | ConvertFrom-Json
        Assert-Setup ($item.name -in $matches.name) "Cannot find $($item.name)"
        Assert-Setup ($item.configure -or $item.install -or $item.run -or $item.includes) "No action for $($item.name)"
    }
    foreach ($case in @{
        'AuToHoTkEy' = 'keyboard'
        'computer name' = 'hostname'
        'install_dotfiles.cmd' = 'dotfiles'
        'emacs' = 'emacs'
        '7-zip' = '7zip'
        'Windows Terminal' = 'windows-terminal'
        'Windows Subsystem' = 'wsl'
        'games\GameStartupPin.ps1' = 'game'
        'games.example.txt' = 'game'
        'games.txt' = 'game'
        'sync' = 'game'
        'stop' = 'game'
        'close' = 'game'
        'kill' = 'game'
        'ssh-copy-id' = 'openssh'
        'authorized_keys' = 'openssh'
        'mDNS' = 'openssh'
        'Enable-Server.ps1' = 'openssh'
    }.GetEnumerator()) {
        $found = Invoke-Entry setup @('search', $case.Key)
        Assert-Setup ($found.Contains("$($case.Value) - ")) "Search failed for $($case.Key)"
    }
    $found = Invoke-Entry setup @('search', 'pin', 'status')
    Assert-Setup ($found.Contains('setup.cmd run game pin status')) 'Missing workflow example'
    $null = Invoke-Entry setup search -ExpectFailure
    $none = Invoke-Entry setup @('search', '*') -ExpectFailure
    Assert-Setup ($none -match 'Matches: 0') 'Search should treat wildcards literally'
    $preview = Invoke-Entry setup @('run', 'wsl')
    Assert-Setup ($preview -match 'Preview only.*enable_wsl.cmd') 'Missing WSL preview'
    $preview = Invoke-Entry setup @('run', 'game', 'pin', 'status')
    Assert-Setup ($preview -match 'Preview only.*game.cmd pin status') 'Missing game preview'
    $preview = Invoke-Entry setup @('run', 'game', 'stop', 'sekiro')
    Assert-Setup ($preview -match 'Preview only.*game.cmd stop sekiro') 'Missing game stop preview'
    $null = Invoke-Entry setup @('run', 'keyboard') -ExpectFailure
    $null = Invoke-Entry setup @('run', 'game', 'pin', 'invalid', '-Apply') -ExpectFailure
    $path = 'C:\Games\Setup Test\Example.exe'
    $check = Invoke-Entry setup @('run', 'game', 'check', $path, '-Apply')
    Assert-Setup ($check.Contains($path)) 'Game path was not forwarded intact'
    Write-Host 'Passed catalog coverage, search and explicit workflow checks'
}

function Test-ScoopPackages {
    $main = '7zip', 'cmder', 'cygwin', 'make', 'git'
    $extras = 'emacs', 'sharpkeys', 'windows-terminal', 'win-vind', 'autohotkey'
    $catalog = Invoke-Entry setup @('search', 'scoop', '-Json') | ConvertFrom-Json
    $originalScoop = $env:SCOOP
    $originalCalls = $env:Calls
    $env:SCOOP = Join-Path $root 'individual apps'
    $env:Calls = Join-Path $root 'app calls.txt'
    New-Item -ItemType Directory -Path "$env:SCOOP\shims" -Force | Out-Null
    try {
        $expected = @()
        foreach ($app in ($main + $extras)) {
            $bucket = if ($app -in $main) { 'main' } else { 'extras' }
            $package = $catalog | Where-Object name -eq $app
            Assert-Setup (($package.install -join ',') -eq "$bucket/$app") "Wrong install method for $app"
            $preview = Invoke-Entry setup @('install', $app)
            Assert-Setup ($preview.Contains("$bucket/$app") -and $preview -notmatch '(?m)^Configure ') "Bad preview for $app - $preview"
            $null = Invoke-Entry setup @('install', $app, '-Apply')
            if ($app -eq $extras[0]) { $expected += 'bucket add extras' }
            $expected += "install $bucket/$app"
            $actual = (Get-Content $env:Calls) -join ','
            Assert-Setup ($actual -eq ($expected -join ',')) "Unexpected Scoop calls for $app - $actual"
        }
        $null = Invoke-Entry setup @('setup', 'autohotkey', '-Apply')
        $null = Invoke-Entry scoop_install emacs
        Assert-Setup (((Get-Content $env:Calls) -join ',') -eq ($expected -join ',')) 'Repeated a package install'
        Assert-Setup (!(Test-Path $env:Launches)) 'Installing AutoHotkey started a layout'
    } finally {
        $env:SCOOP = $originalScoop
        $env:Calls = $originalCalls
    }
    Write-Host 'Passed individual Scoop package and repeat install checks'
}

function Test-Hostname {
    $active = [Environment]::MachineName
    $status = Invoke-Entry rename_hostname
    Assert-Setup ($status.Contains("Current hostname: $active")) 'Missing hostname status'
    $null = Invoke-Entry rename_hostname @('-Apply') -ExpectFailure
    foreach ($invalid in '123', 'bad.name', 'bad name', 'name-', 'abcdefghijklmnop') {
        $null = Invoke-Entry rename_hostname @($invalid) -ExpectFailure
    }
    $null = Invoke-Entry setup @('configure', 'keyboard', '-Hostname', 'Test-PC') -ExpectFailure
    $target = if ($active -eq 'Test-PC') { 'Other-PC' } else { 'Test-PC' }
    if ($status -notmatch 'Pending hostname') {
        $preview = Invoke-Entry rename_hostname @($target)
        Assert-Setup ($preview.Contains("Rename $active to $target")) 'Missing rename preview'
        $preview = Invoke-Entry setup @('configure', 'hostname', '-Hostname', $active.ToLowerInvariant())
        Assert-Setup ($preview -match 'No change needed') 'Hostname comparison should ignore case'
    }

    Write-Host 'Passed hostname entry point and preview checks'
}

function Test-HostnameApply {
    # Exercise the apply path only with local substitutes for the registry
    # and Windows cmdlet. Keep WhatIf enabled as an additional safeguard.
    $WhatIfPreference = $true
    $active = [Environment]::MachineName
    $target = if ($active -eq 'Test-PC') { 'Other-PC' } else { 'Test-PC' }
    $state = @{ Configured = $active; Calls = 0; Fail = $false; Admin = $false; Prompts = 0 }
    function Get-ItemPropertyValue($LiteralPath, $Name) { $state.Configured }
    function Test-SetupAdministrator { $state.Admin }
    function Start-Process {
        param($FilePath, $ArgumentList, $WorkingDirectory, $Verb, $WindowStyle, [switch]$Wait, [switch]$PassThru)
        $state.Prompts++
        Assert-Setup ($Verb -eq 'RunAs' -and $Wait -and $PassThru) 'Expected synchronous elevation'
        Assert-Setup ($FilePath -eq "$PSHOME\powershell.exe" -and $WorkingDirectory -eq $PSHOME) 'Unexpected elevation path'
        $expected = "-NoProfile -ExecutionPolicy RemoteSigned -NonInteractive -Command `"Rename-Computer -NewName '$target' -Force -ErrorAction Stop`""
        Assert-Setup ($ArgumentList -eq $expected) 'Unexpected elevated command'
        if ($state.Cancel) { throw [ComponentModel.Win32Exception]::new(1223) }
        if ($state.Fail) { return [pscustomobject]@{ ExitCode = 1 } }
        if (!$state.SkipChange) { $state.Configured = $target }
        return [pscustomobject]@{ ExitCode = 0 }
    }
    function Rename-Computer {
        [CmdletBinding()]
        param([string]$NewName, [switch]$Force, [switch]$PassThru)
        $state.Calls++
        if ($state.Fail) { throw 'Simulated denial' }
        $state.Configured = $NewName
        if ($PassThru) { [pscustomobject]@{ HasSucceeded = $true } }
    }
    $configure = Join-Path $repo 'packages\hostname\Configure-Hostname.ps1'
    $null = & $configure -Hostname $target -Preview
    $null = & $configure -Hostname $active
    Assert-Setup ($state.Calls -eq 0 -and $state.Prompts -eq 0) 'Preview or unchanged hostname attempted a rename'
    foreach ($case in @{ Cancel = 'canceled'; Fail = 'exit 1'; SkipChange = 'did not record' }.GetEnumerator()) {
        $state[$case.Key] = $true
        try {
            $null = & $configure -Hostname $target
            throw "Unexpected elevation success for $($case.Key)"
        } catch {
            if ($_ -notmatch $case.Value) { throw }
        } finally {
            $state[$case.Key] = $false
        }
    }
    $result = & $configure -Hostname $target
    Assert-Setup ($state.Prompts -eq 4 -and $state.Calls -eq 0 -and $result -match 'Restart Windows') 'UAC rename failed'
    $null = & $configure -Hostname $target
    Assert-Setup ($state.Prompts -eq 4) 'Pending rename requested elevation again'

    $state.Configured = $active
    $state.Admin = $true
    $result = & $configure -Hostname $target
    Assert-Setup ($state.Configured -eq $target -and $result -match 'Restart Windows') 'Rename failed'
    $result = & $configure -Hostname $target
    Assert-Setup ($result -match 'Pending hostname' -and $state.Calls -eq 1) 'Repeated a pending rename'
    try {
        $null = & $configure -Hostname $active
        throw 'Overwrote a pending rename'
    } catch {
        if ($_ -notmatch 'Restart Windows before') { throw }
    }
    $state.Configured = $active
    $state.Fail = $true
    try {
        $null = & $configure -Hostname $target
        throw 'Ignored Windows rename error'
    } catch {
        if ($_ -notmatch 'Simulated denial') { throw }
    }
    Assert-Setup ($state.Prompts -eq 4) 'Already elevated session requested approval again'
    Write-Host 'Passed simulated elevation, cancellation, hostname rename and pending restart checks'
}

function Test-OpenSSH {
    $tokens = $null
    $errors = $null
    foreach ($script in 'Configure-OpenSSH.ps1', 'Enable-Server.ps1', 'Add-AuthorizedKey.ps1') {
        $null = [Management.Automation.Language.Parser]::ParseFile("$repo\packages\openssh\$script", [ref]$tokens, [ref]$errors)
        Assert-Setup (!$errors.Count) "Syntax error in ${script}: $errors"
    }

    $installPreview = Invoke-Entry setup @('install', 'openssh')
    Assert-Setup ($installPreview -match 'Install the Windows OpenSSH Server' -and $installPreview -notmatch 'Start sshd') 'Bad openssh install preview'
    $setupPreview = Invoke-Entry setup @('setup', 'openssh')
    Assert-Setup ($setupPreview -match 'Install the Windows OpenSSH Server' -and $setupPreview -match 'Start sshd' -and $setupPreview -match '\.local' -and $setupPreview -match 'DefaultShell') 'Bad openssh setup preview'
    $null = Invoke-Entry setup @('run', 'openssh') -ExpectFailure

    $keyDir = Join-Path $root 'ssh keys'
    New-Item -ItemType Directory -Path $keyDir -Force | Out-Null
    $keyBase = Join-Path $keyDir 'test_ed25519'
    & "$env:SystemRoot\System32\OpenSSH\ssh-keygen.exe" -q -t ed25519 -N '""' -C 'unit-test' -f $keyBase
    if ($LASTEXITCODE) { throw 'Failed to generate temporary SSH keypair' }
    $pubPath = "$keyBase.pub"
    $pubLine = [IO.File]::ReadAllText($pubPath).Trim()
    $pubKey = ($pubLine -split '\s+', 3)[0..1] -join ' '

    $cfgPreview = Invoke-Entry setup @('configure', 'openssh', '-PublicKeyPath', $pubPath)
    Assert-Setup ($cfgPreview -match 'Public key for' -and $cfgPreview -match 'ED25519' -and $cfgPreview -notmatch 'Install the Windows OpenSSH Server') 'Bad openssh configure preview'
    $aliasPreview = Invoke-Entry setup @('configure', 'openssh', '-PublicKey', $pubPath)
    Assert-Setup ($aliasPreview -match 'Public key for') 'PublicKey alias failed'
    $null = Invoke-Entry setup @('install', 'openssh', '-PublicKeyPath', $pubPath) -ExpectFailure
    $null = Invoke-Entry setup @('configure', 'keyboard', '-PublicKeyPath', $pubPath) -ExpectFailure
    $null = Invoke-Entry setup @('configure', 'openssh', '-PublicKeyPath', $keyBase) -ExpectFailure
    $null = Invoke-Entry setup @('configure', 'openssh', '-PublicKeyPath', "$keyBase.missing") -ExpectFailure

    $multiPath = Join-Path $keyDir 'multi.pub'
    [IO.File]::WriteAllText($multiPath, "$pubLine`r`n$pubLine`r`n")
    $null = Invoke-Entry setup @('configure', 'openssh', '-PublicKeyPath', $multiPath) -ExpectFailure
    $badPath = Join-Path $keyDir 'bad.pub'
    [IO.File]::WriteAllText($badPath, 'ssh-ed25519 NOTVALID!!! bad')
    $null = Invoke-Entry setup @('configure', 'openssh', '-PublicKeyPath', $badPath) -ExpectFailure

    Write-Host 'Passed OpenSSH previews and key validation checks'
}

function Test-OpenSSHKeys {
    $keyDir = Join-Path $root 'auth_keys_test'
    $authDir = Join-Path $root 'user_ssh'
    New-Item -ItemType Directory -Path $keyDir -Force | Out-Null
    $keyBase = Join-Path $keyDir 'test_ed25519'
    & "$env:SystemRoot\System32\OpenSSH\ssh-keygen.exe" -q -t ed25519 -N '""' -C 'unit-test' -f $keyBase
    if ($LASTEXITCODE) { throw 'Failed to generate temporary SSH keypair' }
    $pubKey = (([IO.File]::ReadAllText("$keyBase.pub").Trim()) -split '\s+', 3)[0..1] -join ' '

    $addKey = "$repo\packages\openssh\Add-AuthorizedKey.ps1"
    $out = & $addKey -Directory $authDir -Key $pubKey
    Assert-Setup ($out -match 'Added public key') 'Expected key creation'
    $keysFile = Join-Path $authDir 'authorized_keys'
    $out = & $addKey -Directory $authDir -Key $pubKey
    Assert-Setup ($out -match 'already present') 'Duplicate key was added again'
    Assert-Setup (@(Get-Content -LiteralPath $keysFile).Count -eq 1) 'Expected single key line'

    # Keep existing key options and append without losing line separation.
    $restricted = "from=`"192.168.5.0/24`" $pubKey old-comment"
    [IO.File]::WriteAllText($keysFile, $restricted, [Text.UTF8Encoding]::new($false))
    $out = & $addKey -Directory $authDir -Key $pubKey
    Assert-Setup ($out -match 'already present' -and [IO.File]::ReadAllText($keysFile) -eq $restricted) 'Overwrote existing key options'

    $keyBase2 = Join-Path $keyDir 'test2_ed25519'
    & "$env:SystemRoot\System32\OpenSSH\ssh-keygen.exe" -q -t ed25519 -N '""' -C 'unit-test-2' -f $keyBase2
    $pubKey2 = (([IO.File]::ReadAllText("$keyBase2.pub").Trim()) -split '\s+', 3)[0..1] -join ' '
    $out = & $addKey -Directory $authDir -Key $pubKey2
    Assert-Setup ($out -match 'Added public key') 'Second key was not added'
    $lines = Get-Content -LiteralPath $keysFile
    Assert-Setup ($lines.Count -eq 2 -and $lines[0] -eq $restricted -and $lines[1] -eq $pubKey2) 'Append without trailing newline corrupted authorized_keys'

    Write-Host 'Passed authorized_keys creation, dedup and append checks'
}

function Test-OpenSSHApply {
    $state = @{ Admin = $false; Cancel = $false; ExitCode = 0; ServiceStatus = 'Running'; Prompts = 0; Calls = 0 }
    function Test-SetupAdministrator { $state.Admin }
    function Get-Service($Name) { [pscustomobject]@{ Name = $Name; Status = $state.ServiceStatus } }
    function Start-Process {
        param($FilePath, $ArgumentList, $WorkingDirectory, $Verb, $WindowStyle, [switch]$Wait, [switch]$PassThru)
        $state.Calls++
        if ($Verb -eq 'RunAs') { $state.Prompts++ }
        Assert-Setup ($Wait -and $PassThru -and $WindowStyle -eq 'Hidden') 'Expected hidden synchronous helper launch'
        Assert-Setup ($FilePath -eq "$PSHOME\powershell.exe" -and $WorkingDirectory -eq $PSHOME) 'Unexpected helper executable'
        Assert-Setup ($ArgumentList -match 'Enable-Server\.ps1' -and $ArgumentList -match '-ExecutionPolicy RemoteSigned') 'Unexpected helper arguments'
        if ($state.Cancel) { throw [ComponentModel.Win32Exception]::new(1223) }
        return [pscustomobject]@{ ExitCode = $state.ExitCode }
    }
    $configure = "$repo\packages\openssh\Configure-OpenSSH.ps1"
    $state.Cancel = $true
    try {
        $null = & $configure -Phase setup
        throw 'Unexpected success after UAC cancel'
    } catch {
        if ($_ -notmatch 'canceled') { throw }
    } finally {
        $state.Cancel = $false
    }
    $state.ExitCode = 5
    try {
        $null = & $configure -Phase setup
        throw 'Unexpected success after helper failure'
    } catch {
        if ($_ -notmatch 'exit 5') { throw }
    } finally {
        $state.ExitCode = 0
    }
    $state.ServiceStatus = 'Stopped'
    $null = & $configure -Phase install
    try {
        $null = & $configure -Phase configure
        throw 'Ignored stopped sshd service'
    } catch {
        if ($_ -notmatch 'not running') { throw }
    }
    $state.ServiceStatus = 'Running'
    $state.Admin = $true
    $out = & $configure -Phase setup
    Assert-Setup ($state.Calls -eq 5 -and $state.Prompts -eq 4 -and $out -match '\.local') 'Elevated run should skip RunAs'
    Write-Host 'Passed simulated OpenSSH elevation, cancellation and service checks'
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
setlocal
echo %*>>"%Calls%"
if "%~1"=="bucket" (
    mkdir "%SCOOP%\buckets\%~3"
    exit /b 0
)
for /f "tokens=2 delims=/" %%A in ("%~2") do set "app=%%A"
if "%app%"=="git" copy /y "%~dp0fixture.exe" "%SCOOP%\shims\git.exe" >nul
if "%app%"=="autohotkey" (
    if "%FakeInstall%"=="fail" exit /b 42
    if "%FakeInstall%"=="empty" exit /b 0
    copy /y "%~dp0fixture.exe" "%SCOOP%\shims\autohotkey.exe" >nul
)
if "%~1"=="install" mkdir "%SCOOP%\apps\%app%\current"
exit /b 0
'@ | Set-Content -Encoding Ascii "$bin\scoop.cmd"
    @'
@echo off
setlocal
if /i "%~1"=="status" (
    echo [OK] %~3\.codex\AGENTS.md
    echo [OK] %~3\.gitconfig
) else (
    >>"%Calls%" echo dotfiles
)
exit /b 0
'@ | Set-Content -Encoding Ascii "$dotfiles\install.cmd"

    Test-HostnameApply
    Test-OpenSSHApply
    Test-OpenSSHKeys
    $env:PSExecutionPolicyPreference = 'Restricted'
    Assert-Setup ((Get-ExecutionPolicy) -eq 'Restricted') 'Expected a restricted parent'
    Test-Catalog
    $list = Invoke-Entry setup list
    Assert-Setup ($list -match 'keyboard' -and $list -match 'workstation' -and $list -match 'hostname' -and $list -match 'openssh') 'Missing package'
    Test-Hostname
    Test-OpenSSH
    $preview = Invoke-Entry setup @('setup', 'workstation')
    Assert-Setup ($preview -match 'autohotkey' -and $preview -match 'Configure dotfiles') 'Incomplete preview'
    Assert-Setup ($preview -notmatch 'Configure hostname') 'Workstation setup should leave the hostname alone'
    Assert-Setup ($preview -notmatch 'Start sshd') 'Workstation setup should leave OpenSSH alone'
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
    Test-ScoopPackages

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
    $expected = 'install main/git,bucket add extras,install extras/autohotkey,install extras/autohotkey,install extras/autohotkey'
    Assert-Setup ($calls -eq $expected) "Unexpected Scoop calls: $calls"
    Write-Host 'Passed targeted install, shim reuse and layout switching'

    $null = Invoke-Entry scoop_install unknown -ExpectFailure
    $null = Invoke-Entry setup_windows @('-Layout', 'unknown') -ExpectFailure
    $null = Invoke-Entry install_dotfiles @('-HomeDirectory', $root, '-Layout', 'mac') -ExpectFailure
    $null = Invoke-Entry scoop_install
    $calls = Get-Content $env:Calls
    $desktop = 'extras/sharpkeys', 'main/cmder', 'extras/windows-terminal', 'main/cygwin',
        'main/7zip', 'main/make', 'extras/win-vind', 'extras/emacs'
    foreach ($app in $desktop) {
        Assert-Setup (@($calls -eq "install $app").Count -eq 1) "Expected one workstation install of $app"
    }
    Assert-Setup ($calls -notcontains 'dotfiles') 'Install-only command configured dotfiles'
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
