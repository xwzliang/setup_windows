Write-Host 'Choose a keyboard layout'
Write-Host '  1. win   Swap Windows and Ctrl (default)'
Write-Host '  2. alt   Swap Alt and Ctrl'
Write-Host '  3. mac   Swap Command and Ctrl, map Caps Lock to Escape'

while ($true) {
    Write-Host 'Enter a number or name [1] ' -NoNewline
    $answer = [Console]::ReadLine()
    if ([Console]::IsInputRedirected) { Write-Host }
    # A closed input stream uses the same default as pressing Enter.
    if ([string]::IsNullOrWhiteSpace($answer)) { return 'win' }
    switch ($answer.Trim()) {
        '1' { return 'win' }
        '2' { return 'alt' }
        '3' { return 'mac' }
        'win' { return 'win' }
        'alt' { return 'alt' }
        'mac' { return 'mac' }
    }
    if ([Console]::IsInputRedirected) { throw "Invalid keyboard layout '$answer'." }
    Write-Host 'Choose 1 (win), 2 (alt) or 3 (mac).'
}
