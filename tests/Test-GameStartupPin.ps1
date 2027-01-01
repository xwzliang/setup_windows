#requires -Version 5.1
# Run via test_game_startup_pin.cmd. Only operate on temporary sleeper processes.
$ErrorActionPreference = 'Stop'
$cmd = Join-Path (Split-Path $PSScriptRoot -Parent) 'game.cmd'
$root = Join-Path $env:TEMP ("Game pin test " + [guid]::NewGuid())
# Keep the test executables outside automatic folders. A real watcher may
# be running at the same time and must never compete with the test watcher.
$library = Join-Path $root 'Test Game'
$game = Join-Path $library 'SampleGame.exe'
$helper = Join-Path $library 'SampleLauncher.exe'
$config = Join-Path $root 'rules.txt'
$log = Join-Path $root 'GameStartupPin\startup-pin.log'
$children = [Collections.ArrayList]::new()
$hostProcess = [Diagnostics.Process]::GetCurrentProcess()
$initial = $hostProcess.ProcessorAffinity
$mask = [int64]$initial.ToInt64()
# Test with CPU 0 excluded if at least three processors are available.
$subset = $mask -band (-bnot 1L)
if (($subset -band ($subset - 1L)) -ne 0) { $mask = $subset }
$pin = $mask -band (-$mask)
if ($mask -eq $pin) { throw 'Tests require at least two available CPUs.' }

function Start-Sleeper($exe) {
    try {
        $hostProcess.ProcessorAffinity = [IntPtr]$mask
        $info = [Diagnostics.ProcessStartInfo]::new($exe)
        $info.UseShellExecute = $false
        $process = [Diagnostics.Process]::Start($info)
        [void]$children.Add($process)
        return $process
    } finally { $hostProcess.ProcessorAffinity = $initial }
}

function Assert-Affinity($process, $expected, $seconds = 2) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        $process.Refresh()
        if ($process.ProcessorAffinity.ToInt64() -eq $expected) { return }
        Start-Sleep -Milliseconds 25
    } while ($timer.Elapsed.TotalSeconds -lt $seconds)
    throw "Expected mask $expected for pid $($process.Id), got $($process.ProcessorAffinity)"
}

function Wait-Log([string]$text) {
    for ($i = 0; $i -lt 100; $i++) {
        if ((Test-Path $log) -and (Select-String -LiteralPath $log -SimpleMatch $text -Quiet)) { return }
        Start-Sleep -Milliseconds 50
    }
    throw "Missing log entry: $text"
}

function Test-Release {
    # Simulate window/memory samples without displaying a game window.
    . (Join-Path (Split-Path $cmd -Parent) 'games\GameStartupPin.ps1') check 'C:\Games\Game.exe' -ConfigFile $config -GeneratedDir $genDir 6>$null
    $p = [pscustomobject]@{ HasExited = $false; MainWindowHandle = 12; WorkingSet64 = 2GB }
    $p | Add-Member ScriptMethod Refresh {}
    $now = Get-Date
    $state = @{ Process = $p; PinnedAt = $now; PeakWS = 0L }
    if (Get-ReleaseReason $state $now) { throw 'Released at first window' }
    if (Get-ReleaseReason $state $now.AddSeconds(10)) { throw 'Missing load delay' }
    if ((Get-ReleaseReason $state $now.AddSeconds(13)) -ne 'loaded') { throw 'Large game release failed' }
    $p.WorkingSet64 = 100MB
    $state = @{ Process = $p; PinnedAt = $now; PeakWS = 0L }
    $null = Get-ReleaseReason $state $now
    $null = Get-ReleaseReason $state $now.AddSeconds(12)
    $p.WorkingSet64 = 150MB
    if (Get-ReleaseReason $state $now.AddSeconds(15)) { throw 'Released during renewed growth' }
    $null = Get-ReleaseReason $state $now.AddSeconds(27)
    if ((Get-ReleaseReason $state $now.AddSeconds(30)) -ne 'memory plateau') { throw 'Small game release failed' }
    if ((Get-ReleaseReason $state $now.AddSeconds(90)) -ne 'post-window timeout') { throw 'Maximum wait failed' }
    Write-Host 'Passed window, load, plateau and timeout checks'
}

New-Item -ItemType Directory -Path $library -Force | Out-Null
Push-Location -LiteralPath $root
try {
    $source = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
public class Sleeper {
    public static void Main() {
        string request = Environment.GetEnvironmentVariable("PIN_TEST_CHILD");
        if (request != null) {
            Environment.SetEnvironmentVariable("PIN_TEST_CHILD", null);
            while (!File.Exists(request)) Thread.Sleep(25);
            var info = new ProcessStartInfo(Process.GetCurrentProcess().MainModule.FileName);
            info.UseShellExecute = false;
            File.WriteAllText(request + ".pid", Process.Start(info).Id.ToString());
        }
        Thread.Sleep(30000);
    }
}
'@
    Add-Type -TypeDefinition $source -OutputAssembly $game -OutputType WindowsApplication
    Copy-Item -LiteralPath $game -Destination $helper
    $env:LOCALAPPDATA = $root
    $genDir = Join-Path $root 'generated'
    Set-Content -LiteralPath $config -Value '@auto'
    Test-Release
    . (Join-Path (Split-Path $cmd -Parent) 'games\GameAliases.ps1')
    $shorthandFile = Join-Path $root 'aliases.json'
    @{
        folder = 'Test Game'
        exepath = $game
        obj = @{ gameDir = $library }
    } | ConvertTo-Json | Set-Content -LiteralPath $shorthandFile -Encoding UTF8
    $parsedAliases = Read-ProgramAliases -AliasFile $shorthandFile -NoSync
    if ($parsedAliases['folder'].gameDir -ne 'C:\Games\Test Game') { throw "Bad folder alias: $($parsedAliases['folder'].gameDir)" }
    if ($parsedAliases['exepath'].exe -ne 'SampleGame.exe' -or $parsedAliases['exepath'].gameDir -ne $library) { throw 'Bad exe path alias' }
    if ($parsedAliases['obj'].exe -ne 'SampleGame.exe') { throw "Expected SampleGame.exe (skipping SampleLauncher.exe), got $($parsedAliases['obj'].exe)" }

    # Test single-file config parsing, common folder lookup, opt-in pinning, and auto-generation.
    $singleCfg = Join-Path $root 'games.txt'
    $singleGen = Join-Path $root 'single-gen'
    Set-Content -LiteralPath $singleCfg -Value @(
        'sample = SampleGame.exe'
        '+pinned = SampleGame.exe'
        "direct = $game"
        'folder = Test Game'
        '!ignored = SampleLauncher.exe'
        '+gtav = C:\Games\Grand Theft Auto V\GTA5.exe'
        '+gtave = C:\Games\Grand Theft Auto V Enhanced\GTA5_Enhanced.exe'
        'plain = C:\Games\Plain\PlainGame.exe'
    )
    if (-not (Sync-GameConfig -ConfigFile $singleCfg -GeneratedDir $singleGen -SearchRoots @($root) -Force)) {
        throw 'Sync-GameConfig did not generate outputs'
    }
    $genAliasFile = Get-ProgramAliasFile -GeneratedDir $singleGen
    $genPinnedFile = Get-PinnedGamesFile -GeneratedDir $singleGen
    if (-not (Test-Path -LiteralPath $genAliasFile) -or -not (Test-Path -LiteralPath $genPinnedFile)) {
        throw 'Generated files missing'
    }
    $genAliases = Read-ProgramAliases -AliasFile $genAliasFile -NoSync
    if ($genAliases['sample'].gameDir -ne $library -or $genAliases['sample'].exe -ne 'SampleGame.exe') {
        throw "Bad bare-exe discovery: $($genAliases['sample'].gameDir)\$($genAliases['sample'].exe)"
    }
    if ($genAliases['direct'].gameDir -ne $library -or $genAliases['direct'].exe -ne 'SampleGame.exe') {
        throw 'Bad full-path entry in games.txt'
    }
    if ($genAliases['folder'].gameDir -ne $library -or $genAliases['folder'].exe -ne 'SampleGame.exe') {
        throw 'Bad folder-name entry in games.txt'
    }
    if ($genAliases['plain'].exe -ne 'PlainGame.exe') {
        throw 'Bad plain alias entry in games.txt'
    }
    if ($genAliases['gtave'].windowClass -ne 'sgaWindow') {
        throw "Expected known-game default windowClass for gtave, got '$($genAliases['gtave'].windowClass)'"
    }
    $genPinText = Get-Content -LiteralPath $genPinnedFile -Raw
    if ($genPinText -match '(?m)^@auto\r?$' -or $genPinText -match 'PlainGame\.exe') {
        throw "Plain aliases must not be pinned by default:`n$genPinText"
    }
    if ($genPinText -notmatch '(?m)^SampleGame\.exe\r?$' -or $genPinText -notmatch '(?m)^!SampleLauncher\.exe\r?$') {
        throw "Unexpected generated pinned_games.txt:`n$genPinText"
    }
    Write-Host 'Passed single config parsing, common folder discovery and opt-in auto-generation'

    $env:PSExecutionPolicyPreference = 'Restricted'
    Set-Content -LiteralPath $config -Value '@auto','Known.exe','D:\Custom\*\Game*.exe','!Ignore*.exe'
    $cases = @{
        'C:\Games\Foo\Foo.exe' = 'pin:'
        'C:\games\direct.exe' = 'pin:'
        'C:\gAmEs\Foo\Binaries\Win64\Foo-Win64-Shipping.exe' = 'pin:'
        'C:\GamesBackup\Foo.exe' = 'skip:'
        'C:\games\Foo\launcher.exe' = 'skip:'
        'C:\Games\Foo\SampleLauncher.exe' = 'skip:'
        'C:\Games\Foo\CrashBandicoot.exe' = 'pin:'
        '\\server\library\steamapps\common\Title\Win64\Title.exe' = 'pin:'
        'D:\XboxGames\Title\Content\Title.exe' = 'pin:'
        'C:\Games\Foo\IgnoreMe.exe' = 'skip:'
        'C:\Games\Foo\CrashReportClient.exe' = 'skip:'
        'C:\Program Files\Epic Games\Launcher\Engine\Tool.exe' = 'skip:'
        'C:\Office\Editor.exe' = 'skip:'
        'C:\Other\Known.exe' = 'pin:'
        'D:\Custom\Game\Game64.exe' = 'pin:'
        'C:\Games\Sekiro Shadows Die Twice\sekiro.exe' = 'skip:'
    }
    foreach ($image in $cases.Keys) {
        $result = & $cmd check $image -ConfigFile $config -GeneratedDir $singleGen
        if ($LASTEXITCODE -or $result -notlike ($cases[$image] + '*')) { throw "Bad match: $image $result" }
    }
    $ErrorActionPreference = 'Continue'
    & $cmd check 2>&1 | Out-Null
    $ErrorActionPreference = 'Stop'
    if (!$LASTEXITCODE) { throw 'Missing argument succeeded' }
    Set-Content -LiteralPath $config -Value 'gtav','!gtave'
    $gtavCheck = & $cmd check gtav -ConfigFile $config -GeneratedDir $singleGen
    if ($LASTEXITCODE -or $gtavCheck -notlike 'pin: GTA5.exe -- * (alias: gtav)') { throw "Bad gtav alias check: $gtavCheck" }
    $gtaveCheck = & $cmd check GTAVE -ConfigFile $config -GeneratedDir $singleGen
    if ($LASTEXITCODE -or $gtaveCheck -notlike 'skip: !GTA5_Enhanced.exe -- * (alias: gtave)') { throw "Bad gtave alias exclusion: $gtaveCheck" }
    Set-Content -LiteralPath $config -Value 'plain = PlainGame.exe','+sample = SampleGame.exe','!ignored = SampleLauncher.exe'
    $plainCheck = & $cmd check plain -ConfigFile $config -GeneratedDir $singleGen
    if ($LASTEXITCODE -or $plainCheck -notlike 'skip: no matching rule -- *PlainGame.exe (alias: plain)') { throw "Plain alias should not be pinned: $plainCheck" }
    $inlineCheck = & $cmd check sample -ConfigFile $config -GeneratedDir $singleGen
    if ($LASTEXITCODE -or $inlineCheck -notlike 'pin: SampleGame.exe -- * (alias: sample)') { throw "Bad opt-in alias check: $inlineCheck" }
    $inlineExcl = & $cmd check ignored -ConfigFile $config -GeneratedDir $singleGen
    if ($LASTEXITCODE -or $inlineExcl -notlike 'skip: !SampleLauncher.exe -- * (alias: ignored)') { throw "Bad inline alias exclusion: $inlineExcl" }
    # Games broken by the startup pin stay skipped even when opted in with +.
    Set-Content -LiteralPath $config -Value '+sekiro = sekiro.exe'
    $blockedCheck = & $cmd check 'C:\Games\Sekiro Shadows Die Twice\sekiro.exe' -ConfigFile $config -GeneratedDir $singleGen
    if ($LASTEXITCODE -or $blockedCheck -notlike 'skip: startup pin breaks this game -- *sekiro.exe') { throw "Bad startup-pin block check: $blockedCheck" }
    if (-not (Test-StartupPinBlocked 'sekiro') -or -not (Test-StartupPinBlocked 'C:\Games\Sekiro Shadows Die Twice\SEKIRO.EXE') -or (Test-StartupPinBlocked 'SampleGame.exe')) {
        throw 'Bad startup-pin block list'
    }
    Write-Host 'Passed matching, alias expansion, startup-pin block list and error propagation'
    Set-Content -LiteralPath $config -Value $game
    $argsLine = '/d /c ""{0}" watch -ConfigFile "{1}" -GeneratedDir "{2}" -PinTimeoutSec 2 -RunSeconds 12"' -f $cmd, $config, $singleGen
    $old = Start-Sleeper $game
    $watcher = Start-Process -FilePath $env:ComSpec -ArgumentList $argsLine -WindowStyle Hidden -PassThru
    Wait-Log 'watcher started'
    $request = Join-Path $root 'start-child'
    $env:PIN_TEST_CHILD = $request
    $first = Start-Sleeper $game
    $env:PIN_TEST_CHILD = $null
    $ignored = Start-Sleeper $helper
    Assert-Affinity $first $pin
    Assert-Affinity $ignored $mask 0
    Assert-Affinity $old $mask 0
    Set-Content -LiteralPath $request -Value 'start'
    for ($i = 0; $i -lt 60 -and !(Test-Path "$request.pid"); $i++) { Start-Sleep -Milliseconds 25 }
    $inherited = Get-Process -Id ([int](Get-Content -LiteralPath "$request.pid" -Raw))
    if ($inherited.Path -ne $game) { throw 'Unexpected child process' }
    [void]$children.Add($inherited)
    Assert-Affinity $inherited $pin 0
    Assert-Affinity $first $mask 4
    Assert-Affinity $inherited $mask 4
    Wait-Log 'no window timeout'
    Write-Host 'Passed new-game detection, helper exclusion and parent/child mask restoration'

    Add-Content -LiteralPath $config -Value '!SampleGame.exe'
    Wait-Log 'rules reloaded'
    $optOut = Start-Sleeper $game
    Start-Sleep -Milliseconds 300
    Assert-Affinity $optOut $mask 0
    Set-Content -LiteralPath $config -Value $game
    for ($i = 0; $i -lt 60; $i++) {
        if (@(Select-String -LiteralPath $log -SimpleMatch 'rules reloaded').Count -ge 2) { break }
        Start-Sleep -Milliseconds 50
    }
    $last = Start-Sleeper $game
    Assert-Affinity $last $pin
    $stop = [Threading.EventWaitHandle]::OpenExisting('Local\GameStartupPin-' + $config.Replace('\','/').ToLowerInvariant())
    try { [void]$stop.Set() } finally { $stop.Dispose() }
    if (!$watcher.WaitForExit(5000) -or $watcher.ExitCode) { throw 'Watcher failed to stop cleanly' }
    Assert-Affinity $last $mask
    Wait-Log 'watcher stopping'
    Write-Host 'Passed live reload and shutdown restoration'

    # Test game.cmd stop/close/kill on a temporary sleeper process using a temp config.
    $tokens = $null; $errors = $null
    foreach ($s in 'Setup-Game.ps1', 'Center-Game.ps1') {
        $p = Join-Path (Split-Path $cmd -Parent) "games\$s"
        $null = [Management.Automation.Language.Parser]::ParseFile($p, [ref]$tokens, [ref]$errors)
        if ($errors.Count) { throw "Syntax error in ${s}: $errors" }
    }
    $stopTestCfg = Join-Path $root 'stop_games.txt'
    $stopTestGen = Join-Path $root 'stop_gen'
    Set-Content -LiteralPath $stopTestCfg -Value @("sleeper = $game") -Encoding UTF8
    $stopSleeper = Start-Sleeper $game
    $stopOut = & $cmd kill sleeper -ConfigFile $stopTestCfg -GeneratedDir $stopTestGen
    if ($LASTEXITCODE -ne 0 -or $stopOut -notmatch 'Force-stopped') { throw "game.cmd kill sleeper failed ($LASTEXITCODE): $stopOut" }
    if (-not $stopSleeper.WaitForExit(3000)) { throw 'Sleeper did not exit after kill' }
    $stopSleeper2 = Start-Sleeper $game
    $stopNoAlias = & $cmd stop -ConfigFile $stopTestCfg -GeneratedDir $stopTestGen
    if ($LASTEXITCODE -ne 0 -or $stopNoAlias -notmatch 'Closed') { throw "game.cmd stop (auto-detect) failed ($LASTEXITCODE): $stopNoAlias" }
    if (-not $stopSleeper2.WaitForExit(5000)) { throw 'Sleeper did not exit after stop' }
    $stopAgain = & $cmd stop sleeper -ConfigFile $stopTestCfg -GeneratedDir $stopTestGen
    if ($LASTEXITCODE -ne 0 -or $stopAgain -notmatch 'not running') { throw "game.cmd stop sleeper (not running) failed ($LASTEXITCODE): $stopAgain" }
    $stopNone = & $cmd close -ConfigFile $stopTestCfg -GeneratedDir $stopTestGen -SearchRoots @($root)
    if ($LASTEXITCODE -ne 0 -or $stopNone -notmatch 'No running games') { throw "game.cmd close (none running) failed ($LASTEXITCODE): $stopNone" }

    # Common game folder fallback (no alias in config, helper ignored, missing config ok).
    $emptyCfg = Join-Path $root 'empty_games.txt'
    $emptyGen = Join-Path $root 'empty_gen'
    Set-Content -LiteralPath $emptyCfg -Value '# empty' -Encoding UTF8
    $ignoredHelper = Start-Sleeper $helper
    $commonGame = Start-Sleeper $game
    try {
        $stopCommon = (& $cmd kill -ConfigFile $emptyCfg -GeneratedDir $emptyGen -SearchRoots @($root)) | Out-String
        if ($LASTEXITCODE -ne 0 -or $stopCommon -notmatch 'Found running game in common folder' -or $stopCommon -notmatch 'Force-stopped') {
            throw "game.cmd kill common-folder fallback failed ($LASTEXITCODE): $stopCommon"
        }
        if (-not $commonGame.WaitForExit(3000)) { throw 'Common-folder game did not exit' }
        if ($ignoredHelper.HasExited) { throw 'Helper executable should have been ignored' }

        # Config alias takes priority over common game folders.
        $secondExe = Join-Path $library 'OtherGame.exe'
        Copy-Item -LiteralPath $game -Destination $secondExe
        $commonOther = Start-Sleeper $secondExe
        $configuredOne = Start-Sleeper $game
        try {
            $stopPriority = (& $cmd kill -ConfigFile $stopTestCfg -GeneratedDir $stopTestGen -SearchRoots @($root)) | Out-String
            if ($LASTEXITCODE -ne 0 -or $stopPriority -notmatch '\(sleeper\)') {
                throw "game.cmd kill should prefer games.txt over common folders ($LASTEXITCODE): $stopPriority"
            }
            if (-not $configuredOne.WaitForExit(3000)) { throw 'Configured game did not exit' }
            if ($commonOther.HasExited) { throw 'Unconfigured game should remain running when config matched' }
        } finally {
            if (-not $commonOther.HasExited) { $commonOther.Kill(); $commonOther.WaitForExit() }
        }

        # Multiple running games in common folders should report both and fail safely.
        $multiA = Start-Sleeper $game
        $multiB = Start-Sleeper $secondExe
        try {
            $ErrorActionPreference = 'Continue'
            $multiOut = & $cmd stop -ConfigFile (Join-Path $root 'missing_games.txt') -GeneratedDir $emptyGen -SearchRoots @($root) 2>&1 | Out-String
            $ErrorActionPreference = 'Stop'
            if ($LASTEXITCODE -eq 0 -or $multiOut -notmatch 'Multiple games are running') {
                throw "Expected multiple-games error ($LASTEXITCODE): $multiOut"
            }
        } finally {
            foreach ($mp in $multiA, $multiB) {
                if (-not $mp.HasExited) { $mp.Kill(); $mp.WaitForExit() }
            }
        }
    } finally {
        if (-not $ignoredHelper.HasExited) { $ignoredHelper.Kill(); $ignoredHelper.WaitForExit() }
    }
    Write-Host 'Passed game.cmd stop/close/kill and common-folder fallback checks'
} catch {
    if (Test-Path $log) { Get-Content $log | Write-Host }
    throw
} finally {
    foreach ($child in $children) {
        if (!$child.HasExited) { $child.Kill(); $child.WaitForExit() }
        $child.Dispose()
    }
    if ($watcher -and !$watcher.HasExited) { [void]$watcher.WaitForExit(15000) }
    Pop-Location
    if ((Resolve-Path -LiteralPath $root).ProviderPath -eq $root -and (Split-Path $root -Parent) -eq $env:TEMP) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
