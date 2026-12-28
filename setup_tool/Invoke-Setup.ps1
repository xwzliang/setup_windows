[CmdletBinding(PositionalBinding=$false)]
param(
    [Parameter(Position=0)][ValidateSet('list', 'search', 'show', 'install', 'configure', 'setup', 'run')]
    [string]$Action = 'list',
    [Parameter(Position=1)][string]$Package,
    [Parameter(Position=2, ValueFromRemainingArguments)][string[]]$Arguments,
    [ValidateSet('win', 'alt', 'mac', 'default')][string]$Layout = 'win',
    [ValidateNotNullOrEmpty()][string]$Hostname,
    [Alias('PublicKey')][ValidateNotNullOrEmpty()][string]$PublicKeyPath,
    [ValidateNotNullOrEmpty()][string]$HomeDirectory = $HOME,
    [ValidateNotNullOrEmpty()][string]$StartupDirectory,
    [switch]$Apply,
    [Alias('-json')][switch]$Json
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Catalog.ps1"

function Test-SetupAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if ($Action -in 'list', 'search') {
    if ($Action -eq 'list' -and $Package) { throw 'Usage: setup.cmd list [-Json]' }
    $query = ("$Package " + ($Arguments -join ' ')).Trim().Replace('\', '/')
    if ($Action -eq 'search' -and !$query) { throw 'Usage: setup.cmd search TERM [-Json]' }

    $items = @(Find-SetupPackage $query)
    if ($Json) { ConvertTo-Json -InputObject $items -Depth 20 }
    else { Show-SetupCatalog $items $query }
    if (!$items.Count) { exit 1 }
    return
}
if ($Json) { throw 'Use -Json with list or search.' }
if (!$Package) { throw 'Usage: setup.cmd list | search TERM | show|install|configure|setup|run NAME [-Apply]' }

# Resolve the entire plan before making changes.
$root = Read-Package $Package
if ($Action -eq 'show') {
    Write-Output "$Package - $($root.description)"
    foreach ($example in $root.examples) { Write-Output "  $example" }
    $Apply = $false
}
if ($Action -eq 'run' -or $root.run) {
    if (!$root.run) { throw "No run command for $Package. Use setup.cmd show $Package." }
    if ($Action -eq 'show') {
        Write-Output 'Add -Apply to execute a command.'
        return
    }
    if ($Action -ne 'run') { throw "Use setup.cmd run $Package. See setup.cmd show $Package for examples." }
    foreach ($key in 'Layout', 'Hostname', 'HomeDirectory', 'StartupDirectory', 'PublicKeyPath') {
        if ($PSBoundParameters.ContainsKey($key)) { throw "$key does not apply to run $Package." }
    }
    if ($Arguments -and !$root.arguments) { throw "$Package takes no arguments." }
    if ($root.arguments -and !$Arguments) { throw "Missing arguments. See setup.cmd show $Package." }
    $entry = Join-Path (Split-Path $PSScriptRoot -Parent) $root.run
    if (!(Test-Path -LiteralPath $entry -PathType Leaf)) { throw "Missing $entry" }
    if (!$Apply) {
        $command = (@($root.run) + $Arguments) -join ' '
        Write-Output "Preview only. Add -Apply to run $($command.Trim())"
        return
    }
    & $entry @Arguments
    exit $LASTEXITCODE
}
if ($Arguments) {
    if ($Arguments.Count -ne 1 -or $PSBoundParameters.ContainsKey('Layout')) { throw 'Expected one layout.' }
    $Layout = $Arguments[0]
    $PSBoundParameters['Layout'] = $Layout
}
if ($Layout -eq 'default') { $Layout = 'win' }
$parameters = @{
    Layout = $Layout
    HomeDirectory = [IO.Path]::GetFullPath($HomeDirectory)
}
if ($StartupDirectory) { $parameters.StartupDirectory = [IO.Path]::GetFullPath($StartupDirectory) }
if ($Hostname) { $parameters.Hostname = $Hostname }
if ($PublicKeyPath) { $parameters.PublicKeyPath = [IO.Path]::GetFullPath($PublicKeyPath) }
$apps = @()
$buckets = @{}
$steps = @()
foreach ($item in (Expand-SetupPackage $root)) {
    $name = $item.name
    if ($item.install) { $apps += $item.install }
    if ($item.buckets) {
        foreach ($bucket in $item.buckets.PSObject.Properties) { $buckets[$bucket.Name] = $bucket.Value }
    }
    if ($item.configure -and ($Action -ne 'install' -or $item.handlesInstall)) {
        $script = Join-Path $catalog "$name\$($item.configure)"
        if (!(Test-Path -LiteralPath $script -PathType Leaf)) { throw "Missing $script" }
        $options = @{}
        if ($item.handlesInstall) { $options.Phase = $Action }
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
if ($Action -eq 'configure') { $apps = @(); $buckets = @{} }
foreach ($key in $parameters.Keys) {
    if ($PSBoundParameters.ContainsKey($key) -and $key -notin $steps.Options.Keys) {
        throw "$key does not apply to $Action $Package."
    }
}

$apps = @($apps | Select-Object -Unique)
if ($apps) {
    Write-Output "Install missing apps via Scoop: $($apps -join ', ')"
    if ($apps -like 'extras/*') { Write-Output 'Add the Extras bucket with Git if needed.' }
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
