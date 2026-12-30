param([string]$HomeDirectory = $HOME)
$ErrorActionPreference = 'Stop'

$dotfiles = Join-Path $HomeDirectory 'git\dotfiles'
if (!(Test-Path -LiteralPath (Join-Path $dotfiles '.git'))) {
    git.exe clone https://github.com/xwzliang/dotfiles.git $dotfiles
    if ($LASTEXITCODE) { throw "Could not clone dotfiles into $dotfiles" }
}

$installer = Join-Path $dotfiles 'install.cmd'
if (!(Test-Path -LiteralPath $installer -PathType Leaf)) { throw "Missing $installer" }
$origin = git.exe -C $dotfiles remote get-url origin
if ($LASTEXITCODE -or $origin -notmatch '^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)xwzliang/dotfiles(\.git)?/?$') {
    throw 'Expected xwzliang/dotfiles as the GitHub origin.'
}

& $installer -HomeDirectory $HomeDirectory
if ($LASTEXITCODE) { throw "Dotfiles installer failed (exit code $LASTEXITCODE)" }
$status = & $installer status -HomeDirectory $HomeDirectory
if ($LASTEXITCODE) { throw "Dotfiles status check failed (exit code $LASTEXITCODE)" }
foreach ($relative in '.codex\AGENTS.md', '.gitconfig') {
    $target = Join-Path $HomeDirectory $relative
    if ($status -notcontains "[OK] $target") { throw "Verification failed for $target" }
    Write-Output "Verified $target"
}
