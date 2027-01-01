#requires -Version 5.1
# Shared config parser, executable discovery, and generator for games\games.txt.
#
# games\games.txt (gitignored; copy from games\games.example.txt) accepts:
#   gtav = GTA5.exe                    alias only (launch/stop; NOT CPU-pinned)
#   +gtave = GTA5_Enhanced.exe         alias + OPT IN to startup CPU pinning
#   elden = D:\Games\Game\elden.exe    alias + full path to exe (or folder)
#   hades = Hades                      alias + folder name in common game folders
#   !tool = Tool.exe                   alias + exclude from startup pinning
#   @auto                              optional: pin all common game folders
#                                      (off by default; can break some games)
#   MyGame.exe / D:\Lib\*\*.exe        unnamed startup-pin rule
#   !SomeGame.exe / !D:\Tools\*        unnamed startup-pin exclusion
#
# Exes in $script:PinBlockedImages (Sekiro) are never pinned as a safety net,
# even when opted in with + or matched by @auto.
#
# Auto-generated outputs (gitignored) under games\generated\:
#   program_aliases.json               resolved alias profiles
#   pinned_games.txt                   startup-pin watcher rules

$script:HelperPattern = '^(steam|steamservice|steamwebhelper|GalaxyClient|EADesktop|UbisoftConnect|cmd|powershell|pwsh|conhost|wscript|cscript)\.exe$|' +
    'launcher|bootstrap|crash(Handler|Report|Pad|Sender)|reporter|helper|webview|updater|patcher|anticheat|battleye|unins|redist|prereq|setup|install|overlay|benchmark|dedicatedserver|_BE\.exe$|^start_protected_game'
$script:SkipDirPattern = '\\(Steamworks Shared|Steam Controller Configs|_?CommonRedist|Redist|Prereqs?|EasyAntiCheat[^\\]*|BattlEye|Engine\\Extras|Epic Games\\Launcher|Epic Online Services|Support|Tools|__?Installer|Installers?)(\\|$)'

# Games whose startup breaks when the startup-pin watcher forces them onto one
# CPU. Sekiro's GXBS task system starts with a reduced worker pool under the
# pin and crashes at the end of the opening movie (0xc0000005 at
# sekiro.exe+0x1e68c6). They are skipped even when games.txt lists them
# explicitly. See docs/sekiro-startup-pin-crash.md.
$script:PinBlockedImages = @('sekiro.exe')

function Test-StartupPinBlocked {
    param([Parameter(Mandatory)][string]$ImagePath)
    if (-not $ImagePath) { return $false }
    $name = [IO.Path]::GetFileName($ImagePath.Replace('/', '\'))
    if ($name -notlike '*.exe') { $name = "$name.exe" }
    foreach ($blocked in $script:PinBlockedImages) {
        if ($name -ieq $blocked) { return $true }
    }
    return $false
}

# Optional built-in metadata for known games so games.txt only needs alias = exe.
$script:KnownGameDefaults = @{
    'gta5.exe' = @{
        launcher           = 'GTAVLauncher.exe'
        docsSubdir         = 'Rockstar Games\GTA V'
        centerAutostartVbs = 'GTAV-Legacy-Center-Autostart.vbs'
        desktopLauncherVbs = 'GTA V Legacy (Centered).vbs'
        logSubdir          = 'GTAV_Tools\gtav'
        backupSubdir       = 'GTAV_state_backups\gtav'
    }
    'gta5_enhanced.exe' = @{
        launcher           = 'PlayGTAV.exe'
        windowClass        = 'sgaWindow'
        docsSubdir         = 'Rockstar Games\GTAV Enhanced'
        emuDir             = 'C:\Users\Public\Documents\Socialclub\RUNE\GTAV Enhanced\101001101010'
        centerAutostartVbs = 'GTAV-Center-Autostart.vbs'
        desktopLauncherVbs = 'GTA V (Centered).vbs'
        logSubdir          = 'GTAV_Tools'
        backupSubdir       = 'GTAV_state_backups\auto'
    }
}

function Get-GamesConfigFile {
    return (Join-Path $PSScriptRoot 'games.txt')
}

function Get-GamesExampleFile {
    return (Join-Path $PSScriptRoot 'games.example.txt')
}

function Get-GeneratedGamesDir {
    return (Join-Path $PSScriptRoot 'generated')
}

function Get-ProgramAliasFile {
    param([string]$GeneratedDir = (Get-GeneratedGamesDir))
    return (Join-Path $GeneratedDir 'program_aliases.json')
}

function Get-PinnedGamesFile {
    param([string]$GeneratedDir = (Get-GeneratedGamesDir))
    return (Join-Path $GeneratedDir 'pinned_games.txt')
}

function Get-CommonGameRoots {
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $roots = [Collections.Generic.List[string]]::new()

    $addRoot = {
        param([string]$Candidate)
        if (-not $Candidate) { return }
        $normalized = $Candidate.Trim().Replace('/', '\').TrimEnd('\')
        if (-not $normalized -or $normalized.StartsWith('\\')) { return }
        if ($seen.Add($normalized) -and (Test-Path -LiteralPath $normalized -PathType Container)) {
            [void]$roots.Add($normalized)
        }
    }

    $drives = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady })
    $relativeRoots = @(
        'Games',
        'SteamLibrary\steamapps\common',
        'Program Files (x86)\Steam\steamapps\common',
        'Program Files\Steam\steamapps\common',
        'Epic Games',
        'Program Files\Epic Games',
        'Program Files (x86)\Epic Games',
        'GOG Games',
        'Program Files (x86)\GOG Galaxy\Games',
        'Program Files\GOG Galaxy\Games',
        'XboxGames',
        'EA Games',
        'Program Files\EA Games',
        'Origin Games',
        'Program Files (x86)\Origin Games',
        'Ubisoft Game Launcher\games',
        'Program Files (x86)\Ubisoft\Ubisoft Game Launcher\games'
    )

    foreach ($rel in $relativeRoots) {
        foreach ($drive in $drives) {
            & $addRoot (Join-Path $drive.RootDirectory.FullName $rel)
        }
    }

    # Include custom Steam libraries from libraryfolders.vdf on local drives only.
    foreach ($drive in $drives) {
        foreach ($vdfRel in 'Program Files (x86)\Steam\steamapps\libraryfolders.vdf', 'Program Files\Steam\steamapps\libraryfolders.vdf') {
            $vdf = Join-Path $drive.RootDirectory.FullName $vdfRel
            if (-not (Test-Path -LiteralPath $vdf -PathType Leaf)) { continue }
            try {
                foreach ($line in [IO.File]::ReadAllLines($vdf)) {
                    if ($line -match '"path"\s+"([^"]+)"') {
                        $libPath = $Matches[1] -replace '\\\\', '\'
                        & $addRoot (Join-Path $libPath 'steamapps\common')
                    }
                }
            } catch { }
        }
    }

    return @($roots)
}

function Test-CommonGamePath {
    param(
        [Parameter(Mandatory)][string]$ImagePath,
        [string[]]$SearchRoots
    )
    $normalized = $ImagePath.Trim().Replace('/', '\')
    $name = [IO.Path]::GetFileName($normalized)
    if ($name -notlike '*.exe') { return $false }

    $inRoot = $false
    if ($SearchRoots) {
        foreach ($root in $SearchRoots) {
            if (-not $root) { continue }
            $prefix = $root.Trim().Replace('/', '\').TrimEnd('\') + '\'
            if ($normalized.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                $inRoot = $true
                break
            }
        }
    } else {
        if ($normalized -match '\\(steamapps\\common|Epic Games|GOG Games|XboxGames|EA Games|Origin Games|Ubisoft Game Launcher\\games)\\[^\\]+\\' -or
            $normalized -match '^[a-z]:\\Games\\') {
            $inRoot = $true
        } else {
            foreach ($root in @(Get-CommonGameRoots)) {
                $prefix = $root.TrimEnd('\') + '\'
                if ($normalized.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                    $inRoot = $true
                    break
                }
            }
        }
    }
    if (-not $inRoot) { return $false }

    if ($normalized -match $script:SkipDirPattern) { return $false }
    if ($name -match $script:HelperPattern -or $name -ieq 'PlayGTAV.exe') { return $false }
    return $true
}

function Find-RunningCommonGames {
    param(
        [string[]]$SearchRoots,
        [int]$SessionId = [Diagnostics.Process]::GetCurrentProcess().SessionId
    )
    $groups = @{}
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        if ($p.Id -eq $PID) { continue }
        try {
            if ($p.SessionId -ne $SessionId) { continue }
            $exePath = $p.Path
            if (-not $exePath) { continue }
        } catch {
            continue
        }
        if (-not (Test-CommonGamePath -ImagePath $exePath -SearchRoots $SearchRoots)) { continue }

        $key = $exePath.ToLowerInvariant()
        if (-not $groups.ContainsKey($key)) {
            $dir = Split-Path $exePath -Parent
            $display = if ($dir) { Split-Path $dir -Leaf } else { $p.ProcessName }
            if (-not $display) { $display = $p.ProcessName }
            $groups[$key] = @{
                path        = $exePath
                processName = $p.ProcessName
                displayName = $display
                processes   = [Collections.Generic.List[Diagnostics.Process]]::new()
            }
        }
        [void]$groups[$key].processes.Add($p)
    }

    $results = [Collections.Generic.List[object]]::new()
    foreach ($key in ($groups.Keys | Sort-Object)) {
        $g = $groups[$key]
        [void]$results.Add([pscustomobject]@{
            path        = $g.path
            processName = $g.processName
            displayName = $g.displayName
            processes   = @($g.processes)
        })
    }
    return @($results)
}

function Find-GameExeInCommonFolders {
    param(
        [Parameter(Mandatory)][string]$ExeName,
        [string[]]$SearchRoots,
        [int]$MaxDepth = 4
    )
    if (-not $SearchRoots) { $SearchRoots = @(Get-CommonGameRoots) }
    $leaf = [IO.Path]::GetFileName($ExeName)
    foreach ($root in $SearchRoots) {
        if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        $queue = [Collections.Queue]::new()
        $queue.Enqueue(@{ Path = $root; Depth = 0 })
        while ($queue.Count -gt 0) {
            $item = $queue.Dequeue()
            $hit = Get-ChildItem -LiteralPath $item.Path -Filter $leaf -File -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($hit) { return $hit.FullName }
            if ($item.Depth -ge $MaxDepth) { continue }
            foreach ($sub in @(Get-ChildItem -LiteralPath $item.Path -Directory -ErrorAction SilentlyContinue)) {
                if ($sub.FullName -match $script:SkipDirPattern) { continue }
                $queue.Enqueue(@{ Path = $sub.FullName; Depth = ($item.Depth + 1) })
            }
        }
    }
    return $null
}

function Find-GameFolderInCommonFolders {
    param(
        [Parameter(Mandatory)][string]$FolderName,
        [string[]]$SearchRoots
    )
    if (-not $SearchRoots) { $SearchRoots = @(Get-CommonGameRoots) }
    foreach ($root in $SearchRoots) {
        if (-not $root) { continue }
        $candidate = Join-Path $root $FolderName
        if (Test-Path -LiteralPath $candidate -PathType Container) {
            return $candidate
        }
    }
    return $null
}

function Find-GameExecutable([string]$gameDir, [int]$maxDepth = 3) {
    if (-not $gameDir -or -not (Test-Path -LiteralPath $gameDir -PathType Container)) { return $null }
    $folderName = Split-Path $gameDir -Leaf

    $topCandidates = @(Get-ChildItem -LiteralPath $gameDir -Filter '*.exe' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch $script:HelperPattern })
    if ($topCandidates.Count -eq 1) { return $topCandidates[0].Name }
    if ($topCandidates.Count -gt 1) {
        $exact = $topCandidates | Where-Object { $_.BaseName -ieq $folderName } | Select-Object -First 1
        if ($exact) { return $exact.Name }
        return ($topCandidates | Sort-Object Length -Descending | Select-Object -First 1).Name
    }

    # Fall back to common subfolder layouts (e.g. Binaries\Win64\*-Win64-Shipping.exe).
    $queue = [Collections.Queue]::new()
    $queue.Enqueue(@{ Path = $gameDir; Depth = 0 })
    $subCandidates = [Collections.ArrayList]::new()
    while ($queue.Count -gt 0) {
        $item = $queue.Dequeue()
        if ($item.Depth -ge $maxDepth) { continue }
        foreach ($sub in @(Get-ChildItem -LiteralPath $item.Path -Directory -ErrorAction SilentlyContinue)) {
            if ($sub.FullName -match $script:SkipDirPattern) { continue }
            $queue.Enqueue(@{ Path = $sub.FullName; Depth = ($item.Depth + 1) })
            foreach ($exe in @(Get-ChildItem -LiteralPath $sub.FullName -Filter '*.exe' -File -ErrorAction SilentlyContinue)) {
                if ($exe.Name -notmatch $script:HelperPattern) { [void]$subCandidates.Add($exe) }
            }
        }
    }
    if ($subCandidates.Count -eq 0) { return $null }
    $shipping = $subCandidates | Where-Object { $_.Name -like '*-Win64-Shipping.exe' } | Sort-Object Length -Descending | Select-Object -First 1
    if ($shipping) { $chosen = $shipping }
    else { $chosen = $subCandidates | Sort-Object Length -Descending | Select-Object -First 1 }
    return $chosen.FullName.Substring($gameDir.TrimEnd('\').Length + 1)
}

function ConvertTo-AliasProfile {
    param(
        [Parameter(Mandatory)][string]$aliasKey,
        $raw,
        [string]$defaultGamesRoot = 'C:\Games',
        [string[]]$SearchRoots
    )
    $gameDir = ''
    $exe = ''
    $launcher = ''
    $displayName = ''
    $processName = ''
    $launcherProcess = ''
    $windowClass = ''
    $docsSubdir = ''
    $emuDir = ''
    $centerVbs = ''
    $desktopVbs = ''
    $logSubdir = ''
    $backupSubdir = ''

    if ($raw -is [string]) {
        $text = $raw.Trim().Trim('"').Trim("'").Replace('/', '\')
        if ([IO.Path]::IsPathRooted($text)) {
            if ($text -match '\.exe$') {
                $gameDir = Split-Path $text -Parent
                $exe = Split-Path $text -Leaf
            } else {
                $gameDir = $text
            }
        } elseif ($text -match '\\') {
            $resolved = $null
            $roots = if ($SearchRoots) { $SearchRoots } else { @(Get-CommonGameRoots) }
            foreach ($root in $roots) {
                $candidate = Join-Path $root $text
                if (Test-Path -LiteralPath $candidate) { $resolved = $candidate; break }
            }
            if (-not $resolved) { $resolved = Join-Path $defaultGamesRoot $text }
            if ($resolved -match '\.exe$') {
                $gameDir = Split-Path $resolved -Parent
                $exe = Split-Path $resolved -Leaf
            } else {
                $gameDir = $resolved
            }
        } elseif ($text -match '\.exe$') {
            $found = Find-GameExeInCommonFolders -ExeName $text -SearchRoots $SearchRoots
            if ($found) {
                $gameDir = Split-Path $found -Parent
                $exe = Split-Path $found -Leaf
            } else {
                $exe = $text
            }
        } else {
            $foundDir = Find-GameFolderInCommonFolders -FolderName $text -SearchRoots $SearchRoots
            $gameDir = if ($foundDir) { $foundDir } else { Join-Path $defaultGamesRoot $text }
        }
    } elseif ($raw) {
        if ($raw.PSObject.Properties['path'] -and $raw.path) {
            $p = ([string]$raw.path).Trim().Replace('/', '\')
            if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $defaultGamesRoot $p }
            if ($p -match '\.exe$') {
                $gameDir = Split-Path $p -Parent
                $exe = Split-Path $p -Leaf
            } else {
                $gameDir = $p
            }
        }
        if ($raw.PSObject.Properties['gameDir'] -and $raw.gameDir) {
            $gd = ([string]$raw.gameDir).Trim().Replace('/', '\')
            $gameDir = if ([IO.Path]::IsPathRooted($gd)) { $gd } else { Join-Path $defaultGamesRoot $gd }
        } elseif (-not $gameDir -and $raw.PSObject.Properties['folder'] -and $raw.folder) {
            $f = ([string]$raw.folder).Trim().Replace('/', '\')
            $gameDir = if ([IO.Path]::IsPathRooted($f)) { $f } else { Join-Path $defaultGamesRoot $f }
        }
        if ($raw.PSObject.Properties['exe'] -and $raw.exe) { $exe = [string]$raw.exe }
        if ($raw.PSObject.Properties['launcher'] -and $raw.launcher) { $launcher = [string]$raw.launcher }
        if ($raw.PSObject.Properties['displayName'] -and $raw.displayName) { $displayName = [string]$raw.displayName }
        if ($raw.PSObject.Properties['processName'] -and $raw.processName) { $processName = [string]$raw.processName }
        if ($raw.PSObject.Properties['launcherProcess'] -and $raw.launcherProcess) { $launcherProcess = [string]$raw.launcherProcess }
        if ($raw.PSObject.Properties['windowClass']) { $windowClass = [string]$raw.windowClass }
        if ($raw.PSObject.Properties['docsSubdir']) { $docsSubdir = [string]$raw.docsSubdir }
        if ($raw.PSObject.Properties['emuDir']) { $emuDir = [string]$raw.emuDir }
        if ($raw.PSObject.Properties['centerAutostartVbs']) { $centerVbs = [string]$raw.centerAutostartVbs }
        if ($raw.PSObject.Properties['desktopLauncherVbs']) { $desktopVbs = [string]$raw.desktopLauncherVbs }
        if ($raw.PSObject.Properties['logSubdir']) { $logSubdir = [string]$raw.logSubdir }
        if ($raw.PSObject.Properties['backupSubdir']) { $backupSubdir = [string]$raw.backupSubdir }
    }

    if (-not $exe -and $gameDir) {
        $detected = Find-GameExecutable -gameDir $gameDir
        if ($detected) { $exe = $detected }
    }

    # Apply optional known-game defaults when fields were not explicitly provided.
    $exeLeafKey = if ($exe) { [IO.Path]::GetFileName($exe).ToLowerInvariant() } else { '' }
    $known = if ($exeLeafKey -and $script:KnownGameDefaults.ContainsKey($exeLeafKey)) { $script:KnownGameDefaults[$exeLeafKey] } else { $null }
    if ($known) {
        if (-not $launcher -and $known.launcher -and $gameDir -and (Test-Path -LiteralPath (Join-Path $gameDir $known.launcher) -PathType Leaf)) {
            $launcher = $known.launcher
        }
        if (-not $windowClass -and $known.windowClass) { $windowClass = $known.windowClass }
        if (-not $docsSubdir -and $known.docsSubdir) { $docsSubdir = $known.docsSubdir }
        if (-not $emuDir -and $known.emuDir) { $emuDir = $known.emuDir }
        if (-not $centerVbs -and $known.centerAutostartVbs) { $centerVbs = $known.centerAutostartVbs }
        if (-not $desktopVbs -and $known.desktopLauncherVbs) { $desktopVbs = $known.desktopLauncherVbs }
        if (-not $logSubdir -and $known.logSubdir) { $logSubdir = $known.logSubdir }
        if (-not $backupSubdir -and $known.backupSubdir) { $backupSubdir = $known.backupSubdir }
    }

    if (-not $launcher) { $launcher = $exe }
    if (-not $displayName) {
        if ($gameDir) { $displayName = Split-Path $gameDir -Leaf }
        elseif ($exe) { $displayName = [IO.Path]::GetFileNameWithoutExtension($exe) }
        else { $displayName = $aliasKey }
    }
    if (-not $processName -and $exe) { $processName = [IO.Path]::GetFileNameWithoutExtension($exe) }
    if (-not $launcherProcess -and $launcher) { $launcherProcess = [IO.Path]::GetFileNameWithoutExtension($launcher) }
    if (-not $centerVbs) { $centerVbs = "GameCenter-$aliasKey-Autostart.vbs" }
    if (-not $desktopVbs) {
        $safeName = $displayName -replace '[\\/:*?"<>|]', '_'
        $desktopVbs = "$safeName (Centered).vbs"
    }
    if (-not $logSubdir) { $logSubdir = "GameLauncher\$aliasKey" }
    if (-not $backupSubdir) { $backupSubdir = "GameLauncher\$aliasKey\backups" }

    return [pscustomobject]@{
        alias              = $aliasKey
        displayName        = $displayName
        gameDir            = $gameDir
        exe                = $exe
        launcher           = $launcher
        processName        = $processName
        launcherProcess    = $launcherProcess
        windowClass        = $windowClass
        docsSubdir         = $docsSubdir
        emuDir             = $emuDir
        centerAutostartVbs = $centerVbs
        desktopLauncherVbs = $desktopVbs
        logSubdir          = $logSubdir
        backupSubdir       = $backupSubdir
    }
}

function Write-TextAtomic {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Content
    )
    $dir = Split-Path $Path -Parent
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    $tmp = Join-Path $dir ('.' + [IO.Path]::GetFileName($Path) + '.' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($tmp, $Content, [Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $tmp -Destination $Path -Force
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
}

function Expand-AliasPattern([string]$pattern, $aliases) {
    $key = $pattern.Trim().ToLowerInvariant()
    if ($aliases -and $aliases.ContainsKey($key)) {
        $entry = $aliases[$key]
        if ($entry.exe) {
            if ($entry.exe -match '[\\/]' -and $entry.gameDir) { return (Join-Path $entry.gameDir $entry.exe) }
            return $entry.exe
        }
    }
    return $pattern
}

function Read-PinRules {
    param(
        [string]$RuleFile,
        $Aliases
    )
    $rules = @{ Auto = $false; Include = @(); Exclude = @(); MissingConfig = $false }
    if (-not $RuleFile -or -not (Test-Path -LiteralPath $RuleFile -PathType Leaf)) { return $rules }
    foreach ($line in [IO.File]::ReadAllLines($RuleFile)) {
        $text = $line.Trim().Replace('/', '\')
        if (!$text -or $text.StartsWith('#') -or $text.StartsWith(';')) { continue }
        if ($text -eq '@auto') { $rules.Auto = $true; continue }
        if ($text -match '^([+!]?[^=]+?)\s*=\s*(.+)$') {
            $rawAlias = $Matches[1].Trim()
            $rawVal = $Matches[2].Trim().Trim('"').Trim("'")
            $mode = 'none'
            if ($rawAlias.StartsWith('!')) {
                $mode = 'exclude'
                $rawAlias = $rawAlias.Substring(1).Trim()
            } elseif ($rawAlias.StartsWith('+')) {
                $mode = 'include'
                $rawAlias = $rawAlias.Substring(1).Trim()
            }
            if ($mode -eq 'none') { continue }
            $aliasKey = $rawAlias.ToLowerInvariant()
            $pattern = Expand-AliasPattern $aliasKey $Aliases
            if ($pattern -eq $aliasKey) {
                $pattern = $rawVal
            }
            if ($mode -eq 'exclude') { $rules.Exclude += $pattern } else { $rules.Include += $pattern }
            continue
        }
        if ($text.StartsWith('!')) { $rules.Exclude += (Expand-AliasPattern $text.Substring(1).Trim() $Aliases) }
        else { $rules.Include += (Expand-AliasPattern $text $Aliases) }
    }
    return $rules
}

function Get-StartupPinRule {
    param(
        $Rules,
        [Parameter(Mandatory)][string]$ImagePath
    )
    $image = $ImagePath.Replace('/', '\')
    $name = [IO.Path]::GetFileName($image)
    if (Test-StartupPinBlocked $name) { return 'skip: startup pin breaks this game' }
    if (-not $Rules) { return 'skip: no matching rule' }
    foreach ($pattern in $Rules.Exclude) {
        if ($name -like $pattern -or $image -like $pattern) { return "skip: !$pattern" }
    }
    foreach ($pattern in $Rules.Include) {
        if ($name -like $pattern -or $image -like $pattern) { return "pin: $pattern" }
    }
    if (!$Rules.Auto -or $name -notlike '*.exe') { return 'skip: no matching rule' }

    # Match the running image, including custom Steam drives and UNC libraries.
    # Never crawl game folders or open manifests on network shares.
    if ($image -notmatch '\\(steamapps\\common|Epic Games|GOG Games|XboxGames|EA Games|Origin Games|Ubisoft Game Launcher\\games)\\[^\\]+\\' -and
        $image -notmatch '^[a-z]:\\Games\\') { return 'skip: outside recognized libraries' }

    if ($image -match $script:SkipDirPattern -or
        $name -match $script:HelperPattern -or
        $name -ieq 'PlayGTAV.exe') {
        return 'skip: launcher, helper or installer'
    }
    return 'pin: automatic game folder'
}

function Read-GamesConfig {
    param(
        [string]$ConfigFile = (Get-GamesConfigFile),
        [string[]]$SearchRoots
    )
    $result = @{
        Auto    = $false
        Aliases = @{}
        Include = [Collections.Generic.List[string]]::new()
        Exclude = [Collections.Generic.List[string]]::new()
        Entries = [Collections.Generic.List[object]]::new()
    }
    if (-not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
        return $result
    }

    $roots = if ($SearchRoots) { $SearchRoots } else { $null }
    $lineNo = 0
    foreach ($rawLine in [IO.File]::ReadAllLines($ConfigFile)) {
        $lineNo++
        $text = $rawLine.Trim()
        if (-not $text -or $text.StartsWith('#') -or $text.StartsWith(';')) { continue }
        if ($text -eq '@auto') { $result.Auto = $true; continue }

        if ($text -match '^([+!]?[^=]+?)\s*=\s*(.+)$') {
            $rawAlias = $Matches[1].Trim()
            $rawValue = $Matches[2].Trim()
            $pinMode = 'none'
            if ($rawAlias.StartsWith('!')) {
                $pinMode = 'exclude'
                $rawAlias = $rawAlias.Substring(1).Trim()
            } elseif ($rawAlias.StartsWith('+')) {
                $pinMode = 'include'
                $rawAlias = $rawAlias.Substring(1).Trim()
            }
            $aliasKey = $rawAlias.ToLowerInvariant()
            if (-not $aliasKey) { throw "Missing alias on line $lineNo of $ConfigFile" }
            if ($aliasKey -match '\s') { throw "Invalid alias '$rawAlias' on line $lineNo of $ConfigFile (spaces are not allowed)." }

            if (-not $roots) { $roots = @(Get-CommonGameRoots) }
            $profile = ConvertTo-AliasProfile -aliasKey $aliasKey -raw $rawValue -SearchRoots $roots
            $result.Aliases[$aliasKey] = $profile

            $pattern = ''
            if ($profile.exe) {
                $pattern = if ($profile.exe -match '[\\/]' -and $profile.gameDir) { Join-Path $profile.gameDir $profile.exe }
                           elseif ($rawValue -match '[\\/]' -and $profile.gameDir) { Join-Path $profile.gameDir $profile.exe }
                           else { $profile.exe }
            } elseif ($profile.gameDir) {
                $pattern = Join-Path $profile.gameDir '*'
            }
            if ($pattern) {
                if ($pinMode -eq 'exclude') { [void]$result.Exclude.Add($pattern) }
                elseif ($pinMode -eq 'include') { [void]$result.Include.Add($pattern) }
            }
            [void]$result.Entries.Add([pscustomobject]@{
                alias    = $aliasKey
                pinMode  = $pinMode
                excluded = ($pinMode -eq 'exclude')
                pattern  = $pattern
                profile  = $profile
            })
        } elseif ($text.StartsWith('!')) {
            [void]$result.Exclude.Add($text.Substring(1).Trim().Replace('/', '\'))
        } else {
            [void]$result.Include.Add($text.Replace('/', '\'))
        }
    }

    return $result
}

function Sync-GameConfig {
    param(
        [string]$ConfigFile = (Get-GamesConfigFile),
        [string]$GeneratedDir = (Get-GeneratedGamesDir),
        [string[]]$SearchRoots,
        [switch]$Force
    )
    $aliasFile = Get-ProgramAliasFile -GeneratedDir $GeneratedDir
    $pinnedFile = Get-PinnedGamesFile -GeneratedDir $GeneratedDir

    if (-not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
        return $false
    }

    if (-not $Force -and (Test-Path -LiteralPath $aliasFile -PathType Leaf) -and (Test-Path -LiteralPath $pinnedFile -PathType Leaf)) {
        $srcTime = [IO.File]::GetLastWriteTimeUtc($ConfigFile)
        $aliasTime = [IO.File]::GetLastWriteTimeUtc($aliasFile)
        $pinTime = [IO.File]::GetLastWriteTimeUtc($pinnedFile)
        if ($aliasTime -ge $srcTime -and $pinTime -ge $srcTime) {
            return $true
        }
    }

    $cfg = Read-GamesConfig -ConfigFile $ConfigFile -SearchRoots $SearchRoots

    # Write generated program_aliases.json with deterministic key order.
    $ordered = [ordered]@{}
    foreach ($key in ($cfg.Aliases.Keys | Sort-Object)) {
        $ordered[$key] = $cfg.Aliases[$key]
    }
    $json = if ($ordered.Count -gt 0) {
        $ordered | ConvertTo-Json -Depth 5
    } else {
        '{}'
    }
    Write-TextAtomic -Path $aliasFile -Content ($json + [Environment]::NewLine)

    # Write generated pinned_games.txt.
    $lines = [Collections.Generic.List[string]]::new()
    [void]$lines.Add('# AUTO-GENERATED by game.cmd from games\games.txt. Do not edit directly.')
    if ($cfg.Auto) { [void]$lines.Add('@auto') }
    foreach ($p in $cfg.Include) { [void]$lines.Add($p) }
    foreach ($p in $cfg.Exclude) { [void]$lines.Add('!' + $p) }
    Write-TextAtomic -Path $pinnedFile -Content (($lines -join [Environment]::NewLine) + [Environment]::NewLine)

    return $true
}

function Read-ProgramAliases {
    param(
        [string]$AliasFile = (Get-ProgramAliasFile),
        [string]$ConfigFile = (Get-GamesConfigFile),
        [string]$GeneratedDir = (Get-GeneratedGamesDir),
        [switch]$NoSync
    )
    if (-not $NoSync -and $AliasFile -eq (Get-ProgramAliasFile -GeneratedDir $GeneratedDir)) {
        $null = Sync-GameConfig -ConfigFile $ConfigFile -GeneratedDir $GeneratedDir
    }
    if (-not (Test-Path -LiteralPath $AliasFile -PathType Leaf)) { return @{} }
    $raw = Get-Content -LiteralPath $AliasFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $map = @{}
    foreach ($prop in $raw.PSObject.Properties) {
        $key = $prop.Name.Trim().ToLowerInvariant()
        $map[$key] = ConvertTo-AliasProfile -aliasKey $key -raw $prop.Value
    }
    return $map
}
