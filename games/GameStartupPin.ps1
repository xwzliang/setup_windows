#requires -Version 5.1
# Use game.cmd pin (or game.cmd watch/check). Only new processes in this session are eligible.
param(
    [ValidateSet('watch', 'install', 'remove', 'status', 'check')]
    [string]$Action = 'install',
    [string]$Path,
    [string]$ConfigFile,
    [string]$GeneratedDir,
    [int]$PinReleaseDelaySec = 3,
    [int]$ReleaseWorkingSetMB = 1800,
    [int]$PostWindowMinPinSec = 10,
    [int]$PlateauSec = 12,
    [int]$PostWindowMaxPinSec = 90,
    [int]$PinTimeoutSec = 120,
    [ValidateRange(10, 1000)][int]$PollMs = 40,
    [int]$RunSeconds = 0
)

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'GameAliases.ps1')
$DefaultConfigFile = Get-GamesConfigFile
$ExampleConfigFile = Get-GamesExampleFile
$UsingDefaultConfig = -not $PSBoundParameters.ContainsKey('ConfigFile') -or -not $ConfigFile
if ($UsingDefaultConfig) { $ConfigFile = $DefaultConfigFile }
if (-not $GeneratedDir) { $GeneratedDir = Get-GeneratedGamesDir }
$AliasFile = Get-ProgramAliasFile -GeneratedDir $GeneratedDir
$GeneratedPinnedFile = Get-PinnedGamesFile -GeneratedDir $GeneratedDir
$LegacyPinScript = Join-Path $RepoRoot 'game_startup_pin\GameStartupPin.ps1'
$LegacyConfigFile = Join-Path $RepoRoot 'game_startup_pin\pinned_games.txt'
$LogFile = Join-Path $env:LOCALAPPDATA 'GameStartupPin\startup-pin.log'
$AutostartPath = Join-Path ([Environment]::GetFolderPath('Startup')) 'GameStartupPin-Autostart.vbs'
$Session = [Diagnostics.Process]::GetCurrentProcess().SessionId
if ($Action -in 'install', 'remove', 'status' -and ($Path -or $PSBoundParameters.ContainsKey('ConfigFile'))) {
    throw 'Use game.cmd pin install, remove or status without additional paths.'
}
$ConfigFile = [IO.Path]::GetFullPath($ConfigFile)
$StopName = 'Local\GameStartupPin-' + $ConfigFile.Replace('\','/').ToLowerInvariant()
$LegacyStopName = 'Local\GameStartupPin-' + $LegacyConfigFile.Replace('\','/').ToLowerInvariant()

function Write-Log([string]$msg) {
    try {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($LogFile))
        Add-Content -LiteralPath $LogFile -Value ('{0:yyyy-MM-dd HH:mm:ss.fff} {1}' -f (Get-Date), $msg) -Encoding UTF8
    } catch { }
}

function Sync-DefaultConfig([switch]$Force) {
    if (-not $UsingDefaultConfig) { return }
    if (Test-Path -LiteralPath $ConfigFile -PathType Leaf) {
        $null = Sync-GameConfig -ConfigFile $ConfigFile -GeneratedDir $GeneratedDir -Force:$Force
    }
}

function Read-Aliases {
    Sync-DefaultConfig
    return (Read-ProgramAliases -AliasFile $AliasFile -GeneratedDir $GeneratedDir -NoSync)
}

function Expand-AliasPattern([string]$pattern, $aliases) {
    $key = $pattern.Trim().ToLowerInvariant()
    if ($aliases.ContainsKey($key)) {
        $entry = $aliases[$key]
        if ($entry.exe) {
            if ($entry.exe -match '[\\/]' -and $entry.gameDir) { return (Join-Path $entry.gameDir $entry.exe) }
            return $entry.exe
        }
    }
    return $pattern
}

function Read-Rules([switch]$AllowMissingDefault) {
    if ($UsingDefaultConfig) {
        if (-not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
            if ($AllowMissingDefault) {
                return @{ Auto = $true; Include = @(); Exclude = @(); MissingConfig = $true }
            }
            throw "Missing config file: $ConfigFile. Copy $ExampleConfigFile to $ConfigFile and edit it."
        }
        Sync-DefaultConfig
        $aliases = Read-ProgramAliases -AliasFile $AliasFile -GeneratedDir $GeneratedDir -NoSync
        $ruleSource = $GeneratedPinnedFile
    } else {
        $aliases = Read-ProgramAliases -AliasFile $AliasFile -GeneratedDir $GeneratedDir -NoSync
        $ruleSource = $ConfigFile
    }

    $rules = @{ Auto = $false; Include = @(); Exclude = @(); MissingConfig = $false }
    if (-not (Test-Path -LiteralPath $ruleSource -PathType Leaf)) { return $rules }
    foreach ($line in [IO.File]::ReadAllLines($ruleSource)) {
        $text = $line.Trim().Replace('/', '\')
        if (!$text -or $text.StartsWith('#') -or $text.StartsWith(';')) { continue }
        if ($text -eq '@auto') { $rules.Auto = $true; continue }
        if ($text -match '^(!?[^=]+?)\s*=\s*(.+)$') {
            $rawAlias = $Matches[1].Trim()
            $rawVal = $Matches[2].Trim().Trim('"').Trim("'")
            $excluded = $rawAlias.StartsWith('!')
            $aliasKey = $(if ($excluded) { $rawAlias.Substring(1).Trim() } else { $rawAlias }).ToLowerInvariant()
            $pattern = Expand-AliasPattern $aliasKey $aliases
            if ($pattern -eq $aliasKey) {
                $pattern = if ($rawVal -match '[\\/]') { $rawVal } else { $rawVal }
            }
            if ($excluded) { $rules.Exclude += $pattern } else { $rules.Include += $pattern }
            continue
        }
        if ($text.StartsWith('!')) { $rules.Exclude += (Expand-AliasPattern $text.Substring(1).Trim() $aliases) }
        else { $rules.Include += (Expand-AliasPattern $text $aliases) }
    }
    return $rules
}

function Get-GameRule($rules, [string]$image) {
    $image = $image.Replace('/', '\')
    $name = [IO.Path]::GetFileName($image)
    if (Test-StartupPinBlocked $name) { return 'skip: startup pin breaks this game' }
    foreach ($pattern in $rules.Exclude) {
        if ($name -like $pattern -or $image -like $pattern) { return "skip: !$pattern" }
    }
    foreach ($pattern in $rules.Include) {
        if ($name -like $pattern -or $image -like $pattern) { return "pin: $pattern" }
    }
    if (!$rules.Auto -or $name -notlike '*.exe') { return 'skip: no matching rule' }

    # Match the running image, including custom Steam drives and UNC libraries.
    # Never crawl game folders or open manifests on network shares.
    if ($image -notmatch '\\(steamapps\\common|Epic Games|GOG Games|XboxGames|EA Games|Origin Games|Ubisoft Game Launcher\\games)\\[^\\]+\\' -and
        $image -notmatch '^[a-z]:\\Games\\') { return 'skip: outside recognized libraries' }

    if ($image -match '\\(Steamworks Shared|Steam Controller Configs|_?CommonRedist|Redist|Prereqs?|EasyAntiCheat[^\\]*|BattlEye|Engine\\Extras|Epic Games\\Launcher|Epic Online Services|Support|Tools|__?Installer|Installers?)\\' -or
        $name -match 'launcher|bootstrap|crash(Handler|Report|Pad|Sender)|reporter|helper|webview|updater|patcher|anticheat|battleye|unins|redist|prereq|setup|install|overlay|benchmark|dedicatedserver|_BE\.exe$|^start_protected_game' -or
        $name -match '^(steam|steamservice|steamwebhelper|GalaxyClient|EADesktop|UbisoftConnect|PlayGTAV|cmd|powershell|pwsh|conhost|wscript|cscript)\.exe$') {
        return 'skip: launcher, helper or installer'
    }
    return 'pin: automatic game folder'
}

function Get-WatcherProcesses {
    # Only this repo's watcher in our session (or legacy game_startup_pin path), never an editor or a status command.
    $scriptPattern = '(?:' + [regex]::Escape($PSCommandPath) + '|' + [regex]::Escape($LegacyPinScript) + ')'
    $watch = '-File\s+"?' + $scriptPattern + '"?\s+(?:-Action\s+)?watch\s*$'
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe' AND SessionId=$Session" |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match $watch }
}

function Stop-Watcher {
    $workers = @(Get-WatcherProcesses)
    if (!$workers.Count) { return }
    $signals = @()
    foreach ($eventName in @($StopName, $LegacyStopName) | Select-Object -Unique) {
        try { $signals += [Threading.EventWaitHandle]::OpenExisting($eventName) }
        catch [Threading.WaitHandleCannotBeOpenedException] { }
    }
    if (!$signals.Count) {
        # The original watcher had no stop event. Only migrate it when idle.
        if (Get-Process -Name GTA5_Enhanced -ErrorAction SilentlyContinue) {
            throw 'Close the game before upgrading the legacy watcher.'
        }
        foreach ($worker in $workers) {
            if ($worker.CommandLine -notmatch '-Action\s+watch\s*$') {
                throw 'Watcher is starting. Retry in a few seconds.'
            }
            Stop-Process -Id $worker.ProcessId
        }
        return
    }
    foreach ($signal in $signals) {
        try { [void]$signal.Set() } finally { $signal.Dispose() }
    }
    foreach ($worker in $workers) {
        $process = Get-Process -Id $worker.ProcessId -ErrorAction SilentlyContinue
        if ($process -and !$process.WaitForExit(5000)) { throw 'Watcher did not stop. Check the log.' }
    }
}

function Invoke-Install {
    $rules = Read-Rules
    if (!$rules.Auto -and !$rules.Include.Count) { throw "No games enabled in $ConfigFile" }
    # Compile before stopping the existing watcher so a setup error leaves it running.
    Add-Type -Path (Join-Path $PSScriptRoot 'GameProcessSnapshot.cs')
    Stop-Watcher
    $cmd = 'cmd.exe /d /c ""{0}\game.cmd" watch"' -f $RepoRoot
    $vbs = 'CreateObject("WScript.Shell").Run "' + $cmd.Replace('"','""') + '", 0, False'
    Set-Content -LiteralPath $AutostartPath -Value $vbs -Encoding Unicode
    Start-Process -FilePath 'wscript.exe' -ArgumentList ('"{0}"' -f $AutostartPath) -WindowStyle Hidden
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 200
        try {
            $signal = [Threading.EventWaitHandle]::OpenExisting($StopName)
            $signal.Dispose()
            Invoke-Status
            return
        } catch [Threading.WaitHandleCannotBeOpenedException] { }
    }
    throw "Watcher did not start. Check $LogFile"
}

function Invoke-Status {
    Write-Host "Config: $ConfigFile"
    if ($UsingDefaultConfig -and -not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
        Write-Host "Config missing: copy $ExampleConfigFile to $ConfigFile and edit it."
    } else {
        $rules = Read-Rules
        if ($UsingDefaultConfig) { Write-Host "Generated rules: $GeneratedPinnedFile" }
        Write-Host "Automatic game folders: $($rules.Auto)"
        foreach ($p in $rules.Include) { Write-Host "  $p" }
        foreach ($p in $rules.Exclude) { Write-Host "  !$p" }
        if ($script:PinBlockedImages.Count) { Write-Host ("  never pinned: " + ($script:PinBlockedImages -join ', ')) }
    }
    if (Test-Path -LiteralPath $AutostartPath) { Write-Host "Autostart: $AutostartPath" }
    else { Write-Host 'Autostart: not installed' }
    $workers = @(Get-WatcherProcesses)
    if ($workers.Count) { Write-Host "Watcher: running (pid $($workers.ProcessId -join ', '))" }
    else { Write-Host 'Watcher: not running' }
    Write-Host "Log: $LogFile"
    if (Test-Path -LiteralPath $LogFile) { Get-Content -LiteralPath $LogFile -Tail 5 }
}

function Start-Pin($id, $rules, $tracked) {
    $p = $null
    $keep = $false
    try {
        $p = [Diagnostics.Process]::GetProcessById($id)
        if ($p.SessionId -ne $Session) { return }
        $image = $p.MainModule.FileName
        if (!$image) { return }
        $rule = Get-GameRule $rules $image
        if (!$rule.StartsWith('pin:')) { return }

        # Keep this process handle for the whole pin, never reopen a recycled PID.
        $null = $p.Handle
        $original = $p.ProcessorAffinity
        $bits = $original.ToInt64()
        if (!$bits) { return }
        $single = [IntPtr]($bits -band (-$bits))
        if ($single -eq $original) {
            # A game child can inherit our temporary restriction from its parent.
            # Leave independently restricted processes alone.
            if (!$tracked.Count) { return }
            $parent = $tracked[[GameProcessSnapshot]::ParentOf($id)]
            if (!$parent -or $parent.Single -ne $original -or $p.StartTime -lt $parent.PinnedAt) { return }
            $original = $parent.Original
        }
        $state = @{
            Process = $p; Id = $id; Name = $p.ProcessName; PinnedAt = Get-Date
            Original = $original; Single = $single
            WindowSeenAt = $null; PeakWS = 0L; LastGrowAt = $null; ReadyAt = $null
        }
        $p.ProcessorAffinity = $single
        $tracked[$id] = $state
        $keep = $true
        Write-Log ("pinned {0} pid={1} mask={2} original={3} ({4})" -f $state.Name, $id, $single, $original, $rule)
    } catch {
        if ($rule -like 'pin:*') { Write-Log "could not pin pid=$id : $($_.Exception.Message)" }
    } finally {
        if ($p -and !$keep) { $p.Dispose() }
    }
}

function Restore-Pin($t, $reason) {
    $p = $t.Process
    try {
        $p.Refresh()
        if ($p.HasExited) { return $true }
        if ($p.ProcessorAffinity -ne $t.Single) {
            Write-Log "affinity changed externally for $($t.Name) pid=$($t.Id), leaving it alone"
            return $true
        }
        $p.ProcessorAffinity = $t.Original
        Write-Log ("restored {0} pid={1} mask={2} after {3:0.0}s ({4})" -f $t.Name, $t.Id, $t.Original, ((Get-Date) - $t.PinnedAt).TotalSeconds, $reason)
        return $true
    } catch {
        Write-Log "restore failed for pid=$($t.Id): $($_.Exception.Message)"
        return $false
    }
}

function Get-ReleaseReason($t, $now) {
    $p = $t.Process
    $p.Refresh()
    if ($p.HasExited) { return 'exited' }
    if (!$t.WindowSeenAt) {
        if (($now - $t.PinnedAt).TotalSeconds -ge $PinTimeoutSec) { return 'no window timeout' }
        if ($p.MainWindowHandle -eq 0) { return }
        $t.WindowSeenAt = $now
        $t.LastGrowAt = $now
        Write-Log "window appeared for $($t.Name) pid=$($t.Id)"
    }

    # Keep the pin through graphics initialization, including small games
    # whose working set will never reach the large-game threshold.
    $elapsed = ($now - $t.WindowSeenAt).TotalSeconds
    if ($elapsed -ge $PostWindowMaxPinSec) { return 'post-window timeout' }
    $ws = $p.WorkingSet64
    if ($ws -gt $t.PeakWS * 1.05) {
        $t.PeakWS = $ws
        $t.LastGrowAt = $now
    }
    if ($elapsed -lt $PostWindowMinPinSec) { return }
    if ($ReleaseWorkingSetMB -gt 0 -and $ws -ge ([int64]$ReleaseWorkingSetMB * 1MB)) {
        $reason = 'loaded'
    } elseif (($now - $t.LastGrowAt).TotalSeconds -ge $PlateauSec) {
        $reason = 'memory plateau'
    } else {
        $t.ReadyAt = $null
        return
    }
    if (!$t.ReadyAt) { $t.ReadyAt = $now }
    if (($now - $t.ReadyAt).TotalSeconds -ge $PinReleaseDelaySec) { return $reason }
}

function Invoke-Watch {
    Add-Type -Path (Join-Path $PSScriptRoot 'GameProcessSnapshot.cs')
    $snapshot = [GameProcessSnapshot]::new()
    $rules = Read-Rules
    $stamp = [IO.File]::GetLastWriteTimeUtc($ConfigFile)
    $tracked = @{}
    $created = $false
    $stop = [Threading.EventWaitHandle]::new($false, 'ManualReset', $StopName, [ref]$created)
    if (!$created) { $stop.Dispose(); throw 'This watcher is already running.' }
    try {
        $null = $snapshot.Poll()
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $nextReload = 0
        $nextUpdate = 0
        Write-Log "watcher started pid=$PID auto=$($rules.Auto) CPUs=$([Environment]::ProcessorCount) pollMs=$PollMs"
        while (!$stop.WaitOne($PollMs)) {
            if ($RunSeconds -gt 0 -and $clock.Elapsed.TotalSeconds -ge $RunSeconds) { break }
            if ($clock.ElapsedMilliseconds -ge $nextReload) {
                $nextReload = $clock.ElapsedMilliseconds + 1000
                $latest = [IO.File]::GetLastWriteTimeUtc($ConfigFile)
                if ($latest -ne $stamp) {
                    try {
                        Sync-DefaultConfig -Force
                        $rules = Read-Rules
                        $stamp = $latest
                        Write-Log "rules reloaded auto=$($rules.Auto)"
                    } catch { Write-Log "keeping previous rules: $($_.Exception.Message)" }
                }
            }

            foreach ($id in $snapshot.Poll()) {
                Start-Pin $id $rules $tracked
            }
            if (!$tracked.Count -or $clock.ElapsedMilliseconds -lt $nextUpdate) { continue }
            $nextUpdate = $clock.ElapsedMilliseconds + 250
            $now = Get-Date
            foreach ($id in @($tracked.Keys)) {
                $t = $tracked[$id]
                try { $reason = Get-ReleaseReason $t $now }
                catch { $reason = 'process unavailable' }
                if ($reason -and (Restore-Pin $t $reason)) {
                    $t.Process.Dispose()
                    $tracked.Remove($id)
                }
            }
        }
    } finally {
        foreach ($t in $tracked.Values) {
            $null = Restore-Pin $t 'watcher stopping'
            $t.Process.Dispose()
        }
        $stop.Dispose()
        Write-Log 'watcher stopped'
    }
}

switch ($Action) {
    'install' { Invoke-Install }
    'remove'  {
        Stop-Watcher
        if (Test-Path -LiteralPath $AutostartPath) { Remove-Item -LiteralPath $AutostartPath }
        Write-Host 'Watcher and logon autostart removed.'
    }
    'status'  { Invoke-Status }
    'watch'   { Invoke-Watch }
    'check'   {
        if (!$Path) { throw 'Usage: game.cmd check <alias|"C:\Games\Title\Game.exe">' }
        $rules = Read-Rules -AllowMissingDefault
        $aliases = Read-Aliases
        $key = $Path.Trim().ToLowerInvariant()
        $target = $Path
        $note = ''
        if ($aliases.ContainsKey($key)) {
            $entry = $aliases[$key]
            if (-not $entry.exe) {
                Write-Host "skip: executable not found -- $($entry.gameDir) (alias: $key)"
                break
            }
            $target = if ($entry.gameDir) { Join-Path $entry.gameDir $entry.exe } else { $entry.exe }
            $note = " (alias: $key)"
        }
        if ($rules.MissingConfig) { $note += ' (no games\games.txt yet; using default @auto)' }
        Write-Host "$(Get-GameRule $rules $target) -- $target$note"
    }
}
