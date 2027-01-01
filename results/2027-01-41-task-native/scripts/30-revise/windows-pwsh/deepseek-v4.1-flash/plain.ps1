$ErrorActionPreference = 'Stop'

function Stop-WithError {
    param([string]$Message)
    try {
        [Console]::Error.WriteLine($Message)
    } catch {
    }
    exit 1
}

try {
    if ($args.Count -ne 3) {
        Stop-WithError 'Expected exactly three arguments: ROOT OLD NEW.'
    }

    $rootArg = $args[0]
    $oldArg = $args[1]
    $newArg = $args[2]

    if (-not ($rootArg -is [string]) -or -not ($oldArg -is [string]) -or -not ($newArg -is [string])) {
        Stop-WithError 'All arguments must be strings.'
    }
    if ($rootArg.Length -eq 0) {
        Stop-WithError 'ROOT must not be empty.'
    }
    if ($oldArg.Length -eq 0) {
        Stop-WithError 'OLD must not be empty.'
    }

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    try {
        [void]$strictUtf8.GetBytes($oldArg)
        [void]$strictUtf8.GetBytes($newArg)
    } catch {
        Stop-WithError 'OLD and NEW must be valid Unicode strings.'
    }

    $rootFull = $null
    try {
        $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    } catch {
        Stop-WithError 'ROOT is not a valid path.'
    }

    if (-not [System.IO.Directory]::Exists($rootFull)) {
        Stop-WithError 'ROOT must be an existing directory.'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootFull)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Stop-WithError 'ROOT must not be a reparse point.'
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        Stop-WithError 'ROOT must be a directory.'
    }

    $messagePath = [System.IO.Path]::Combine($rootFull, 'message.txt')
    if (-not [System.IO.File]::Exists($messagePath)) {
        Stop-WithError 'message.txt must be an existing regular file.'
    }
    $messageAttributes = [System.IO.File]::GetAttributes($messagePath)
    if (($messageAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Stop-WithError 'message.txt must not be a reparse point.'
    }
    if (($messageAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        Stop-WithError 'message.txt must be a regular file.'
    }

    $rawBytes = [System.IO.File]::ReadAllBytes($messagePath)
    $messageText = $null
    try {
        $messageText = $strictUtf8.GetString($rawBytes)
    } catch {
        Stop-WithError 'message.txt is not valid UTF-8.'
    }

    $oldLength = $oldArg.Length
    $matchIndex = -1
    $matchCount = 0
    $scanIndex = 0
    while ($scanIndex -lt $messageText.Length) {
        $foundIndex = $messageText.IndexOf($oldArg, $scanIndex, [System.StringComparison]::Ordinal)
        if ($foundIndex -lt 0) {
            break
        }
        if ($matchCount -eq 0) {
            $matchIndex = $foundIndex
        }
        $matchCount = $matchCount + 1
        if ($matchCount -gt 1) {
            break
        }
        $scanIndex = $foundIndex + $oldLength
    }

    if ($matchCount -ne 1) {
        Stop-WithError 'Expected exactly one non-overlapping match in message.txt.'
    }

    $resultText = $messageText.Substring(0, $matchIndex) + $newArg + $messageText.Substring($matchIndex + $oldLength)
    $resultBytes = $strictUtf8.GetBytes($resultText)

    [System.IO.File]::WriteAllBytes($messagePath, $resultBytes)
    exit 0
} catch {
    try {
        [Console]::Error.WriteLine($_.Exception.Message)
    } catch {
    }
    exit 1
}
