function Find-AutoHotkey {
    $command = Get-Command AutoHotkey.exe -CommandType Application -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }

    # Standard installations and Scoop installs without a shim.
    foreach ($directory in @(
        "$env:SCOOP\apps\autohotkey\current"
        "$env:ProgramFiles\AutoHotkey"
        "$env:LOCALAPPDATA\Programs\AutoHotkey"
    )) {
        foreach ($file in 'AutoHotkey.exe', 'v2\AutoHotkey.exe', 'v2\AutoHotkey64.exe', 'v2\AutoHotkey32.exe') {
            $path = Join-Path $directory $file
            if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
        }
    }
}
