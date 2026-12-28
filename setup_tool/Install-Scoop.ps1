param([string[]]$Apps, [hashtable]$Buckets)
$ErrorActionPreference = 'Stop'

# Check the interpreter before bootstrapping anything for keyboard setup.
$missing = @(foreach ($app in $Apps) {
    if ($app -eq 'autohotkey') {
        if (!(Find-AutoHotkey)) { $app }
    } elseif ($app -eq 'git') {
        if (!(Get-Command git.exe -ErrorAction SilentlyContinue)) { $app }
    } elseif (!(Test-Path -LiteralPath "$env:SCOOP\apps\$app\current")) {
        $app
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

# Adding buckets requires Git, even if Git was not explicitly requested.
if (!(Get-Command git.exe -ErrorAction SilentlyContinue)) {
    Invoke-Scoop install git
    if (!(Get-Command git.exe -ErrorAction SilentlyContinue)) { throw 'Git missing after Scoop installation.' }
}
$remaining = @($missing -ne 'git')
if ($remaining.Count -and !(Test-Path -LiteralPath "$env:SCOOP\buckets\extras")) {
    Invoke-Scoop bucket add extras
}
foreach ($bucket in $Buckets.Keys) {
    if (!(Test-Path -LiteralPath "$env:SCOOP\buckets\$bucket")) {
        Invoke-Scoop bucket add $bucket $Buckets[$bucket]
    }
}

foreach ($app in $remaining) {
    Invoke-Scoop install $app
    if ($app -eq 'autohotkey' -and !(Find-AutoHotkey)) {
        throw 'Scoop finished but AutoHotkey.exe is still missing. Check the autohotkey installation and shims.'
    }
}
