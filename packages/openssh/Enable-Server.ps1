# Elevated helper for setup.cmd. Never read client key files as administrator.
param(
    [Parameter(Mandatory)][ValidateSet('install','configure','setup')][string]$Phase,
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9_][a-zA-Z0-9_.-]*\z')][string]$Account,
    [Parameter(Mandatory)][guid]$RequestId
)
$ErrorActionPreference = 'Stop'
$log = Join-Path $env:SystemRoot "Logs\SetupOpenSSH-$RequestId.log"
function Write-Status([string]$Message) {
    Add-Content -LiteralPath $log -Encoding UTF8 -Value $Message
}

try {
    $bin = Join-Path $env:SystemRoot 'System32\OpenSSH'
    $config = Join-Path $env:ProgramData 'ssh\sshd_config'
    $service = Get-Service sshd -ErrorAction SilentlyContinue
    if (!$service) {
        if ($Phase -eq 'configure') { throw 'Install the server first with setup.cmd setup openssh -Apply.' }
        Write-Status 'Installing the OpenSSH Server Windows capability.'
        $result = Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
        if ($result.RestartNeeded) { throw 'Restart Windows and run setup.cmd setup openssh -Apply again.' }
        $service = Get-Service sshd
    }
    if (!(Test-Path -LiteralPath "$bin\sshd.exe")) { throw 'Expected the Windows OpenSSH Server in System32\OpenSSH.' }
    Write-Status 'Windows OpenSSH Server is installed.'
    if ($Phase -eq 'install') { exit 0 }

    # Scope the built-in rule before starting the listener. Do not change the
    # network category or expose TCP 22 to the entire Internet.
    $interfaces = @(Get-NetIPConfiguration | Where-Object {
        $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up'
    } | ForEach-Object { $_.InterfaceAlias })
    if ($interfaces.Count -ne 1) { throw 'Connect to one active IPv4 LAN before configuring SSH.' }
    $rule = @{
        Name = 'OpenSSH-Server-In-TCP'
        Direction = 'Inbound'
        Protocol = 'TCP'
        LocalPort = 22
        RemoteAddress = 'LocalSubnet'
        InterfaceAlias = $interfaces[0]
        Action = 'Allow'
        Profile = 'Any'
        Enabled = 'True'
    }
    if (Get-NetFirewallRule -Name $rule.Name -ErrorAction SilentlyContinue) {
        Set-NetFirewallRule @rule
    } else {
        New-NetFirewallRule @rule -DisplayName 'OpenSSH Server (sshd)' | Out-Null
    }
    Write-Status "Allowed inbound TCP 22 from the local subnet on $($interfaces[0])."

    # The first matching AuthorizedKeysFile wins. Use the requested user's
    # own keys ahead of the Windows shared administrators group default.
    $existing = Test-Path -LiteralPath $config
    $source = if ($existing) { $config } else { Join-Path $bin 'sshd_config_default' }
    $original = [IO.File]::ReadAllText($source)
    $marker = "# setup_windows per-user keys for $Account"
    $changed = !$original.Contains($marker)
    if ($changed) {
        $block = "$marker`r`nMatch User $Account`r`n    PubkeyAuthentication yes`r`n    AuthorizedKeysFile .ssh/authorized_keys`r`n"
        $firstMatch = [regex]::Match($original, '(?im)^[ \t]*Match[ \t]+')
        $updated = if ($firstMatch.Success) { $original.Insert($firstMatch.Index, $block) } else { "$original`r`n$block" }
        if ($existing) { Copy-Item -LiteralPath $config -Destination "$config.$RequestId.bak" }
        [IO.File]::WriteAllText($config, $updated, [Text.UTF8Encoding]::new($false))
    }
    try {
        & "$bin\ssh-keygen.exe" -A
        if ($LASTEXITCODE) { throw 'Generating host keys failed.' }
        # ssh-keygen run by an elevated user can leave a user-specific
        # Modify grant. The SYSTEM service rejects those private host keys.
        $privateAcl = [Security.AccessControl.FileSecurity]::new()
        $privateAcl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)')
        foreach ($file in Get-ChildItem -LiteralPath (Split-Path $config) -Filter 'ssh_host_*_key' -File) {
            if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unexpected host key link: $file" }
            Set-Acl -LiteralPath $file.FullName -AclObject $privateAcl
        }
        Write-Status 'Restricted private host keys to SYSTEM and Administrators.'
        & "$bin\sshd.exe" -t
        if ($LASTEXITCODE) { throw 'OpenSSH rejected the server configuration.' }

        # Configure a machine-wide POSIX shell (Git Bash) so ssh-copy-id from
        # Linux/macOS works instead of failing under cmd.exe. Leave custom
        # non-default shells intact.
        $shellKey = 'HKLM:\SOFTWARE\OpenSSH'
        $bashCandidates = @(Join-Path $env:ProgramFiles 'Git\bin\bash.exe')
        if (${env:ProgramFiles(x86)}) {
            $bashCandidates += (Join-Path ${env:ProgramFiles(x86)} 'Git\bin\bash.exe')
        }
        $gitBash = $bashCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        $shellChanged = $false
        if ($gitBash) {
            $currentShell = (Get-ItemProperty -LiteralPath $shellKey -Name DefaultShell -ErrorAction SilentlyContinue).DefaultShell
            $currentOption = (Get-ItemProperty -LiteralPath $shellKey -Name DefaultShellCommandOption -ErrorAction SilentlyContinue).DefaultShellCommandOption
            $canSetShell = !$currentShell -or $currentShell -match '(^|\\)cmd\.exe$' -or $currentShell -eq $gitBash
            if ($canSetShell) {
                if (!(Test-Path -LiteralPath $shellKey)) { New-Item -Path $shellKey -Force | Out-Null }
                if ($currentShell -ne $gitBash) {
                    New-ItemProperty -LiteralPath $shellKey -Name DefaultShell -PropertyType String -Value $gitBash -Force | Out-Null
                    $shellChanged = $true
                }
                if ($currentOption -ne '-c') {
                    New-ItemProperty -LiteralPath $shellKey -Name DefaultShellCommandOption -PropertyType String -Value '-c' -Force | Out-Null
                    $shellChanged = $true
                }
                Write-Status "Configured OpenSSH DefaultShell to $gitBash (-c) for ssh-copy-id support."
            } else {
                Write-Status "Preserved existing OpenSSH DefaultShell ($currentShell)."
            }
        } else {
            Write-Status 'Git for Windows bash.exe not found under Program Files; OpenSSH DefaultShell unchanged.'
        }

        Set-Service sshd -StartupType Automatic
        if ($service.Status -ne 'Running') { Start-Service sshd }
        elseif ($changed -or $shellChanged) { Restart-Service sshd }
        for ($i = 0; $i -lt 15; $i++) {
            Start-Sleep -Milliseconds 500
            $processId = (Get-CimInstance Win32_Service -Filter "Name='sshd'").ProcessId
            if ($processId -and (Get-NetTCPConnection -State Listen -LocalPort 22 -OwningProcess $processId -ErrorAction SilentlyContinue)) { break }
        }
        if ($i -eq 15) {
            $event = Get-WinEvent -LogName 'OpenSSH/Admin' -MaxEvents 1 -ErrorAction SilentlyContinue
            throw "No sshd listener on TCP port 22. $($event.Message)"
        }
    } catch {
        if ($changed) {
            if ($existing) { Copy-Item -LiteralPath "$config.$RequestId.bak" -Destination $config -Force }
            else { Remove-Item -LiteralPath $config }
            if ($service.Status -eq 'Running') { Restart-Service sshd }
        }
        throw
    }
    Write-Status "sshd is listening on port 22 with automatic startup and per-user keys for $Account."
} catch {
    Write-Status "ERROR at line $($_.InvocationInfo.ScriptLineNumber) - $($_.Exception.Message)"
    exit 1
}
