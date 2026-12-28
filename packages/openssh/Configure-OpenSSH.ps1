param(
    [ValidateSet('show','setup','configure','install')][string]$Phase = 'setup',
    [string]$PublicKeyPath,
    [switch]$Preview
)
$ErrorActionPreference = 'Stop'
$account = $env:USERNAME.ToLowerInvariant()
$machine = [Environment]::MachineName.ToLowerInvariant()

if ($PublicKeyPath) {
    if ($Phase -eq 'install') { throw 'Use setup or configure to authorize a public key.' }
    if (!(Test-Path -LiteralPath $PublicKeyPath -PathType Leaf)) { throw 'Public key file not found.' }
    $line = [IO.File]::ReadAllText($PublicKeyPath).Trim()
    $type = 'ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com'
    if ($line -cnotmatch "\A($type)[ \t]+[A-Za-z0-9+/]+={0,2}(?:[ \t]+[^\r\n]*)?\z") {
        throw 'Supply one OpenSSH public key from a .pub file. Never use a private key.'
    }
    $key = ($line -split '\s+', 3)[0..1] -join ' '
    $fingerprint = $key | & "$env:SystemRoot\System32\OpenSSH\ssh-keygen.exe" -l -f -
    if ($LASTEXITCODE) { throw 'Invalid OpenSSH public key.' }
    Write-Output "Public key for $account - $fingerprint"
}
if ($Preview) {
    if ($Phase -ne 'configure') { Write-Output 'Install the Windows OpenSSH Server capability if missing.' }
    if ($Phase -ne 'install') {
        Write-Output "Start sshd automatically. Allow TCP 22 on the active LAN from the local subnet only."
        Write-Output "Use $account's .ssh\authorized_keys in place of any shared administrator keys. Preserve password settings."
        $bashCandidates = @(Join-Path $env:ProgramFiles 'Git\bin\bash.exe')
        if (${env:ProgramFiles(x86)}) {
            $bashCandidates += (Join-Path ${env:ProgramFiles(x86)} 'Git\bin\bash.exe')
        }
        $gitBash = $bashCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        $currentShell = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -ErrorAction SilentlyContinue).DefaultShell
        if ($gitBash -and $currentShell -eq $gitBash) {
            Write-Output "OpenSSH DefaultShell already uses $gitBash so ssh-copy-id works."
        } elseif ($gitBash -and (!$currentShell -or $currentShell -match '(^|\\)cmd\.exe$')) {
            Write-Output "Set OpenSSH DefaultShell to $gitBash (-c) so ssh-copy-id works."
        } elseif ($currentShell) {
            Write-Output "Preserve existing OpenSSH DefaultShell ($currentShell)."
        } else {
            Write-Output 'Git for Windows bash.exe not found under Program Files; OpenSSH DefaultShell unchanged.'
        }
        Write-Output "After setup, try ssh $account@$machine.local on the same network."
    }
    return
}
if ($account -notmatch '^[a-z0-9_][a-z0-9_.-]*\z' -or $env:USERDOMAIN -ne $machine) {
    throw 'Run from a local Windows account with a simple username.'
}

$id = [guid]::NewGuid()
$helper = Join-Path $PSScriptRoot 'Enable-Server.ps1'
$options = @{
    FilePath = Join-Path $PSHOME 'powershell.exe'
    ArgumentList = "-NoProfile -ExecutionPolicy RemoteSigned -NonInteractive -File `"$helper`" -Phase $Phase -Account $account -RequestId $id"
    WorkingDirectory = $PSHOME
    Wait = $true
    PassThru = $true
    WindowStyle = 'Hidden'
}
if (!(Test-SetupAdministrator)) {
    Write-Output 'Approve the Windows administrator prompt for OpenSSH setup.'
    $options.Verb = 'RunAs'
}
try {
    $child = Start-Process @options
} catch {
    $cause = $_.Exception.GetBaseException()
    if ($cause.NativeErrorCode -eq 1223) {
        throw 'Administrator approval was canceled. No OpenSSH changes were made.'
    }
    throw "Could not start OpenSSH setup. $($cause.Message)"
}
$log = Join-Path $env:SystemRoot "Logs\SetupOpenSSH-$id.log"
if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Encoding UTF8 }
if ($child.ExitCode -ne 0) { throw "OpenSSH setup failed (exit $($child.ExitCode)). Check $log" }
if ($Phase -eq 'install') { return }
if ((Get-Service sshd).Status -ne 'Running') { throw 'OpenSSH service is not running.' }

# Add keys as the original user, even when UAC was approved by a different account.
if ($PublicKeyPath) {
    & "$PSScriptRoot\Add-AuthorizedKey.ps1" -Directory "$HOME\.ssh" -Key $key
}
$hostKey = "$env:ProgramData\ssh\ssh_host_ed25519_key.pub"
if (Test-Path -LiteralPath $hostKey) {
    $hostFingerprint = & "$env:SystemRoot\System32\OpenSSH\ssh-keygen.exe" -lf $hostKey
    if (!$LASTEXITCODE) { Write-Output "Server host key - $hostFingerprint" }
}
Write-Output "Try ssh $account@$machine.local from the same LAN."
