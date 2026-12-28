[CmdletBinding(PositionalBinding=$false)]
param(
    [Parameter(Position=0)][ValidateSet('list', 'show', 'install', 'configure', 'setup')]
    [string]$Action = 'list',
    [Parameter(Position=1)][string]$Package,
    [Parameter(Position=2)][ValidateSet('win', 'alt', 'mac', 'default')][string]$Layout = 'win',
    [ValidateNotNullOrEmpty()][string]$Hostname,
    [ValidateNotNullOrEmpty()][string]$HomeDirectory = $HOME,
    [ValidateNotNullOrEmpty()][string]$StartupDirectory,
    [switch]$Apply
)
$ErrorActionPreference = 'Stop'
$catalog = Join-Path $PSScriptRoot '..\packages'

function Read-Package([string]$Name) {
    if ($Name -notmatch '^[a-z0-9_-]+$') { throw "Invalid package name '$Name'." }
    $manifest = Join-Path $catalog "$Name\package.json"
    if (!(Test-Path -LiteralPath $manifest -PathType Leaf)) { throw "Unknown package '$Name'." }
    Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
}

if ($Action -eq 'list') {
    Get-ChildItem -LiteralPath $catalog -Directory | ForEach-Object {
        "$($_.Name) - $((Read-Package $_.Name).description)"
    }
    return
}
if (!$Package) { throw 'Usage: setup.cmd list | show|install|configure|setup NAME [-Apply]' }

# Resolve the entire plan before making changes. Profiles include leaf packages.
$root = Read-Package $Package
if ($Layout -eq 'default') { $Layout = 'win' }
$parameters = @{
    Layout = $Layout
    HomeDirectory = [IO.Path]::GetFullPath($HomeDirectory)
}
if ($StartupDirectory) { $parameters.StartupDirectory = [IO.Path]::GetFullPath($StartupDirectory) }
if ($Hostname) { $parameters.Hostname = $Hostname }
$apps = @()
$buckets = @{}
$steps = @()
$names = @($root.includes | Where-Object { $_ }) + $Package
foreach ($name in $names) {
    $item = if ($name -eq $Package) { $root } else { Read-Package $name }
    if ($name -ne $Package -and $item.includes) { throw "Nested package profile '$name'." }
    if ($item.install) { $apps += $item.install }
    if ($item.buckets) {
        foreach ($bucket in $item.buckets.PSObject.Properties) { $buckets[$bucket.Name] = $bucket.Value }
    }
    if ($item.configure -and $Action -ne 'install') {
        $script = Join-Path $catalog "$name\$($item.configure)"
        if (!(Test-Path -LiteralPath $script -PathType Leaf)) { throw "Missing $script" }
        $options = @{}
        foreach ($key in $item.parameters) {
            if ($parameters.ContainsKey($key)) { $options[$key] = $parameters[$key] }
        }
        $steps += [pscustomobject]@{
            Name = $name
            Script = $script
            Options = $options
            SupportsPreview = $item.supportsPreview
        }
    }
}
if ($Action -eq 'show') {
    Write-Output "$Package - $($root.description)"
    $Apply = $false
}
if ($Action -eq 'configure') { $apps = @(); $buckets = @{} }
foreach ($key in $parameters.Keys) {
    if ($PSBoundParameters.ContainsKey($key) -and $key -notin $steps.Options.Keys) {
        throw "$key does not apply to $Action $Package."
    }
}

$apps = @($apps | Select-Object -Unique)
if ($apps) {
    Write-Output "Install missing apps via Scoop: $($apps -join ', ')"
    Write-Output 'Install Scoop, Git and the Extras bucket as needed.'
}
foreach ($bucket in $buckets.Keys) { Write-Output "Add bucket: $bucket ($($buckets[$bucket]))" }
foreach ($step in $steps) {
    if (!$Apply -and $step.SupportsPreview) {
        $options = $step.Options
        & $step.Script @options -Preview
        continue
    }
    if ($Apply -and $step.Name -eq 'keyboard' -and !$PSBoundParameters.ContainsKey('Layout')) {
        $step.Options.Layout = & "$catalog\keyboard\Select-Layout.ps1"
    }
    $details = $step.Options.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }
    Write-Output "Configure $($step.Name): $details"
}
if (!$Apply) {
    Write-Output 'Preview only. Use -Apply with install, configure or setup to make changes.'
    return
}

if (!$env:SCOOP) { $env:SCOOP = Join-Path $env:USERPROFILE 'scoop' }
$env:PATH = "$env:SCOOP\shims;" + $env:PATH
. "$PSScriptRoot\Find-AutoHotkey.ps1"
if ($apps -or $buckets.Count) {
    & "$PSScriptRoot\Install-Scoop.ps1" -Apps $apps -Buckets $buckets
}
foreach ($step in $steps) {
    $options = $step.Options
    & $step.Script @options
}
