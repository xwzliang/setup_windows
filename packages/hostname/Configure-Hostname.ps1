param([string]$Hostname, [switch]$Preview)
$ErrorActionPreference = 'Stop'

# Windows keeps the new computer name here until it becomes active at restart.
$active = [Environment]::MachineName
$configured = Get-ItemPropertyValue -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' -Name ComputerName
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
    Write-Output "From an administrator terminal, run .\rename_hostname.cmd $Hostname -Apply"
    return
}

try {
    $result = Rename-Computer -NewName $Hostname -Force -PassThru -ErrorAction Stop
} catch {
    throw "Rename failed. Run .\rename_hostname.cmd $Hostname -Apply as administrator. $($_.Exception.Message)"
}
if (!$result.HasSucceeded) { throw "Windows could not rename $active to $Hostname." }
Write-Output "Restart Windows when ready to change the hostname from $active to $Hostname."
