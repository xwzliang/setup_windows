param([string]$Hostname, [switch]$Preview)
$ErrorActionPreference = 'Stop'

# Windows keeps the new computer name here until it becomes active at restart.
$active = [Environment]::MachineName
$nameKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName'
$configured = Get-ItemPropertyValue -LiteralPath $nameKey -Name ComputerName
Write-Output "Current hostname: $active"
if ($configured -ne $active) {
    Write-Output "Pending hostname: $configured. Restart Windows to finish the rename."
}

if (!$Hostname) {
    $usage = 'Usage: rename_hostname.cmd NEW-NAME [-Apply]'
    if (!$Preview) { throw $usage }
    Write-Output $usage
    return
}

# Keep the DNS and NetBIOS names identical by limiting the name to 15 characters.
if ($Hostname.Length -gt 15 -or $Hostname -cmatch '[^a-zA-Z0-9-]' -or
    $Hostname -match '^-|-$|^[0-9]+$') {
    throw 'Use 1-15 letters, digits or internal hyphens. The name cannot be all digits.'
}
if ($configured -eq $Hostname) {
    if ($active -eq $Hostname) { Write-Output "Already named $active. No change needed." }
    return
}
if ($configured -ne $active) {
    throw 'Restart Windows before requesting a different hostname.'
}
if ($Preview) {
    Write-Output "Rename $active to $Hostname. A manual restart will be required."
    Write-Output "Run .\rename_hostname.cmd $Hostname -Apply and approve the Windows prompt if asked."
    return
}

if (Test-SetupAdministrator) {
    $result = Rename-Computer -NewName $Hostname -Force -PassThru -ErrorAction Stop
    if (!$result.HasSucceeded) { throw "Windows could not rename $active to $Hostname." }
} else {
    Write-Output "Requesting administrator approval to rename $active to $Hostname."
    # Elevate only the built-in cmdlet. The validated name contains only
    # ASCII letters, digits and hyphens. Never forward the caller's command line.
    $command = "Rename-Computer -NewName '$Hostname' -Force -ErrorAction Stop"
    $options = @{
        FilePath = Join-Path $PSHOME 'powershell.exe'
        ArgumentList = "-NoProfile -ExecutionPolicy RemoteSigned -NonInteractive -Command `"$command`""
        WorkingDirectory = $PSHOME
        Verb = 'RunAs'
        WindowStyle = 'Hidden'
        Wait = $true
        PassThru = $true
    }
    try {
        $process = Start-Process @options
    } catch {
        $cause = $_.Exception.GetBaseException()
        if ($cause.NativeErrorCode -eq 1223) { throw 'Administrator approval was canceled. No rename was requested.' }
        throw "Could not request administrator approval. $($cause.Message)"
    }
    if ($process.ExitCode -ne 0) {
        throw "Elevated rename failed (exit $($process.ExitCode)). Run .\rename_hostname.cmd $Hostname -Apply in an administrator terminal for Windows error details."
    }
}
if ((Get-ItemPropertyValue -LiteralPath $nameKey -Name ComputerName) -ne $Hostname) {
    throw "Windows did not record $Hostname as the pending hostname."
}
Write-Output "Restart Windows when ready to change the hostname from $active to $Hostname."
