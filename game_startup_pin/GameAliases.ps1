#requires -Version 5.1
# Shared resolver for game_startup_pin\program_aliases.json.
# Entries may be:
#   "hades": "Hades"                                 (folder name under C:\Games)
#   "elden": "D:\\Library\\Game\\eldenring.exe"      (full path to exe or folder)
#   "gtave": { "gameDir": "...", "exe": "...", ... } (object with optional overrides)

$script:HelperPattern = '^(steam|steamservice|steamwebhelper|GalaxyClient|EADesktop|UbisoftConnect|cmd|powershell|pwsh|conhost|wscript|cscript)\.exe$|' +
    'launcher|bootstrap|crash(Handler|Report|Pad|Sender)|reporter|helper|webview|updater|patcher|anticheat|battleye|unins|redist|prereq|setup|install|overlay|benchmark|dedicatedserver|_BE\.exe$|^start_protected_game'
$script:SkipDirPattern = '\\(Steamworks Shared|Steam Controller Configs|_?CommonRedist|Redist|Prereqs?|EasyAntiCheat[^\\]*|BattlEye|Engine\\Extras|Epic Games\\Launcher|Epic Online Services|Support|Tools|__?Installer|Installers?)(\\|$)'

function Get-ProgramAliasFile {
    return (Join-Path $PSScriptRoot 'program_aliases.json')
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

function ConvertTo-AliasProfile([string]$aliasKey, $raw, [string]$defaultGamesRoot = 'C:\Games') {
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
        $text = $raw.Trim().Replace('/', '\')
        if ([IO.Path]::IsPathRooted($text)) {
            if ($text -match '\.exe$') {
                $gameDir = Split-Path $text -Parent
                $exe = Split-Path $text -Leaf
                $launcher = $exe
            } else {
                $gameDir = $text
            }
        } else {
            if ($text -match '\.exe$') {
                $joined = Join-Path $defaultGamesRoot $text
                $gameDir = Split-Path $joined -Parent
                $exe = Split-Path $joined -Leaf
                $launcher = $exe
            } else {
                $gameDir = Join-Path $defaultGamesRoot $text
            }
        }
    } elseif ($raw) {
        if ($raw.PSObject.Properties['path'] -and $raw.path) {
            $p = ([string]$raw.path).Trim().Replace('/', '\')
            if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $defaultGamesRoot $p }
            if ($p -match '\.exe$') {
                $gameDir = Split-Path $p -Parent
                $exe = Split-Path $p -Leaf
                $launcher = $exe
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

function Read-ProgramAliases([string]$AliasFile = (Get-ProgramAliasFile)) {
    if (-not (Test-Path -LiteralPath $AliasFile)) { return @{} }
    $raw = Get-Content -LiteralPath $AliasFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $map = @{}
    foreach ($prop in $raw.PSObject.Properties) {
        $key = $prop.Name.Trim().ToLowerInvariant()
        $map[$key] = ConvertTo-AliasProfile -aliasKey $key -raw $prop.Value
    }
    return $map
}
