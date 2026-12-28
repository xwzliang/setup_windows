param([string[]]$Apps, [hashtable]$Buckets)
$ErrorActionPreference = 'Stop'

# Scoop installs bucket/app but stores it under apps/app/current.
$missing = @(foreach ($spec in $Apps) {
    $app = ($spec -split '/')[-1]
    if ($app -eq 'autohotkey') {
        if (!(Find-AutoHotkey)) { $spec }
    } elseif ($app -eq 'git') {
        if (!(Get-Command git.exe -ErrorAction SilentlyContinue)) { $spec }
    } elseif (!(Test-Path -LiteralPath "$env:SCOOP\apps\$app\current")) {
        $spec
    }
})
if (!$missing -and !$Buckets.Count) { return }

if (!(Get-Command scoop.cmd -ErrorAction SilentlyContinue)) {
    Write-Host 'Installing Scoop...'
    powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -Command "Invoke-Expression (New-Object Net.WebClient).DownloadString('https://get.scoop.sh')"
    if ($LASTEXITCODE) { throw 'Scoop installation failed.' }
}

$scoop = (Get-Command scoop.cmd -CommandType Application).Source
function Invoke-Scoop {
    # CALL preserves EXIT /B from inside a batch block (PowerShell issue #17936).
    cmd.exe /d /c call $scoop @args
    if ($LASTEXITCODE) { throw "scoop $args failed (exit $LASTEXITCODE)." }
}

# Main is built in. Adding another bucket requires Git.
$addExtras = ($missing -like 'extras/*') -and !(Test-Path -LiteralPath "$env:SCOOP\buckets\extras")
if (('main/git' -in $missing -or $addExtras -or $Buckets.Count) -and
    !(Get-Command git.exe -ErrorAction SilentlyContinue)) {
    Invoke-Scoop install main/git
    if (!(Get-Command git.exe -ErrorAction SilentlyContinue)) { throw 'Git missing after Scoop installation.' }
}
if ($addExtras) { Invoke-Scoop bucket add extras }
foreach ($bucket in $Buckets.Keys) {
    if (!(Test-Path -LiteralPath "$env:SCOOP\buckets\$bucket")) {
        Invoke-Scoop bucket add $bucket $Buckets[$bucket]
    }
}

foreach ($spec in $missing) {
    if ($spec -eq 'main/git') { continue }
    Invoke-Scoop install $spec
    if ($spec -eq 'extras/autohotkey' -and !(Find-AutoHotkey)) {
        throw 'Scoop finished but AutoHotkey.exe is still missing. Check the autohotkey installation and shims.'
    }
}
