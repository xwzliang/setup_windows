# The caller has validated and normalized the key with ssh-keygen.
param(
    [Parameter(Mandatory)][string]$Directory,
    [Parameter(Mandatory)][string]$Key
)
$ErrorActionPreference = 'Stop'
$keys = Join-Path $Directory 'authorized_keys'
[void][IO.Directory]::CreateDirectory($Directory)
$old = if ([IO.File]::Exists($keys)) { [IO.File]::ReadAllText($keys) } else { '' }
$algorithm, $blob = $Key -split ' '
$pattern = '(?:^|[ \t])' + [regex]::Escape($algorithm) + '[ \t]+' + [regex]::Escape($blob) + '(?:\s|$)'
foreach ($line in $old -split '\r?\n') {
    # Keep restrictions on existing keys, even when their comments differ.
    if ($line -notmatch '^\s*#' -and $line -cmatch $pattern) {
        Write-Output 'Public key already present. Kept existing options.'
        return
    }
}
$prefix = if ($old -and !$old.EndsWith("`n")) { "`r`n" } else { '' }
[IO.File]::AppendAllText($keys, "$prefix$Key`r`n", [Text.UTF8Encoding]::new($false))
Write-Output "Added public key to $keys"
