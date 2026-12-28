$catalog = Join-Path $PSScriptRoot '..\packages'

function Read-Package([string]$Name) {
    if ($Name -notmatch '^[a-z0-9_-]+$') { throw "Invalid package name '$Name'." }
    $manifest = Join-Path $catalog "$Name\package.json"
    if (!(Test-Path -LiteralPath $manifest -PathType Leaf)) {
        throw "Unknown package '$Name'. Try setup.cmd search $Name"
    }
    $item = Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json
    $item | Add-Member -NotePropertyName name -NotePropertyValue $Name
    return $item
}

function Expand-SetupPackage($Item, [hashtable]$Visited = @{}) {
    # Visit dependencies first. A second visit before completion is a cycle.
    $name = $Item.name
    if ($Visited.ContainsKey($name)) {
        if (!$Visited[$name]) { throw "Circular package include at '$name'." }
        return
    }
    $Visited[$name] = $false
    foreach ($child in $Item.includes) {
        $dependency = Read-Package $child
        if ($dependency.run) { throw "Workflow '$child' requires an explicit setup.cmd run command." }
        Expand-SetupPackage $dependency $Visited
    }
    $Visited[$name] = $true
    $Item
}

function Find-SetupPackage([string]$Query) {
    # Search all manifest fields, including future recipe metadata, without
    # executing the package or interpreting the query as a pattern.
    foreach ($directory in (Get-ChildItem -LiteralPath $catalog -Directory | Sort-Object Name)) {
        $item = Read-Package $directory.Name
        if (!$Query) { $item; continue }
        $path = "packages/$($item.name)"
        $metadata = (ConvertTo-Json $item -Depth 20 -Compress).Replace('\\', '/')
        $index = "$path/package.json $path/$($item.configure) $metadata"
        if ($index.IndexOf($Query, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $item }
    }
}

function Show-SetupCatalog($Items, [string]$Query) {
    foreach ($item in $Items) {
        Write-Output "$($item.name) - $($item.description)"
        if (!$Query) { continue }
        foreach ($example in $item.examples) {
            if ($item.install -or $example.IndexOf($Query, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                Write-Output "  $example"
            }
        }
    }
    if ($Query) { Write-Output "Matches: $($Items.Count). Use setup.cmd show NAME for commands." }
}
