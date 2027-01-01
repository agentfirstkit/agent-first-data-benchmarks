$ErrorActionPreference = 'Stop'

$exitStatus = 0

try {
    $argumentList = $args

    if ($null -eq $argumentList -or $argumentList.Count -ne 3) {
        throw 'Expected exactly three arguments: ROOT OLD NEW.'
    }

    for ($argumentIndex = 0; $argumentIndex -lt 3; $argumentIndex++) {
        if (-not ($argumentList[$argumentIndex] -is [string])) {
            throw 'All arguments must be strings.'
        }
    }

    $rootArgument = [string]$argumentList[0]
    $oldArgument = [string]$argumentList[1]
    $newArgument = [string]$argumentList[2]

    if ($rootArgument.Length -eq 0) {
        throw 'ROOT must not be empty.'
    }

    if ($oldArgument.Length -eq 0) {
        throw 'OLD must not be empty.'
    }

    if (($oldArgument.IndexOf([char]13) -ge 0) -or
        ($oldArgument.IndexOf([char]10) -ge 0)) {
        throw 'OLD must be a single-line string.'
    }

    if (($newArgument.IndexOf([char]13) -ge 0) -or
        ($newArgument.IndexOf([char]10) -ge 0)) {
        throw 'NEW must be a single-line string.'
    }

    $rootUnresolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($rootArgument)
    $rootFullPath = [System.IO.Path]::GetFullPath($rootUnresolved)

    if (-not [System.IO.Directory]::Exists($rootFullPath)) {
        throw 'ROOT must be an existing directory.'
    }

    $rootAttributes = [System.IO.File]::GetAttributes($rootFullPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT must be a directory.'
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $noticePath = [System.IO.Path]::Combine($rootFullPath, 'notice.txt')

    if (-not [System.IO.File]::Exists($noticePath)) {
        throw 'notice.txt does not exist.'
    }

    $noticeAttributes = [System.IO.File]::GetAttributes($noticePath)
    if (($noticeAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'notice.txt must be a regular file.'
    }
    if (($noticeAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'notice.txt must not be a link.'
    }

    $utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)

    # Validate that both replacement strings have valid UTF-8 representations.
    $null = $utf8Strict.GetBytes($oldArgument)
    $null = $utf8Strict.GetBytes($newArgument)

    $contentBytes = [System.IO.File]::ReadAllBytes($noticePath)

    if ($contentBytes.Length -gt 0) {
        if ([System.Array]::IndexOf($contentBytes, [byte]0) -ge 0) {
            throw 'notice.txt must not contain NUL bytes.'
        }
    }

    $contentText = $utf8Strict.GetString($contentBytes)

    $oldLength = $oldArgument.Length
    $searchFrom = 0
    $foundCount = 0
    $firstIndex = -1
    $secondIndex = -1

    while ($searchFrom -le ($contentText.Length - $oldLength)) {
        $foundIndex = $contentText.IndexOf($oldArgument, $searchFrom, [System.StringComparison]::Ordinal)
        if ($foundIndex -lt 0) {
            break
        }

        $foundCount += 1
        if ($foundCount -eq 1) {
            $firstIndex = $foundIndex
        }
        elseif ($foundCount -eq 2) {
            $secondIndex = $foundIndex
        }
        else {
            throw 'OLD must have exactly two non-overlapping matches.'
        }

        $searchFrom = $foundIndex + $oldLength
    }

    if ($foundCount -ne 2) {
        throw 'OLD must have exactly two non-overlapping matches.'
    }

    $betweenStart = $firstIndex + $oldLength
    $betweenLength = $secondIndex - $betweenStart
    $suffixStart = $secondIndex + $oldLength

    $resultText = $contentText.Substring(0, $firstIndex) +
        $newArgument +
        $contentText.Substring($betweenStart, $betweenLength) +
        $newArgument +
        $contentText.Substring($suffixStart)

    $resultBytes = $utf8Strict.GetBytes($resultText)
    [System.IO.File]::WriteAllBytes($noticePath, $resultBytes)
}
catch {
    $exitStatus = 1
    try {
        [Console]::Error.WriteLine($_.Exception.Message)
    }
    catch {
    }
}

exit $exitStatus
