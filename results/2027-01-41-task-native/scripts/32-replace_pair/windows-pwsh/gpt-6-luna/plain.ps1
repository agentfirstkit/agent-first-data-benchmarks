try {
    $argumentList = $args

    if ($argumentList.Count -ne 3) {
        throw 'Expected exactly three positional arguments: ROOT OLD NEW.'
    }

    $rootText = [string]$argumentList[0]
    $oldText = [string]$argumentList[1]
    $newText = [string]$argumentList[2]

    if ($rootText.Length -eq 0) {
        throw 'ROOT must not be empty.'
    }
    if ($oldText.Length -eq 0) {
        throw 'OLD must not be empty.'
    }

    foreach ($argumentText in @($rootText, $oldText, $newText)) {
        if ($argumentText.IndexOf([char]10) -ge 0 -or
            $argumentText.IndexOf([char]13) -ge 0 -or
            $argumentText.IndexOf([char]0x85) -ge 0 -or
            $argumentText.IndexOf([char]0x2028) -ge 0 -or
            $argumentText.IndexOf([char]0x2029) -ge 0) {
            throw 'Arguments must be single-line strings.'
        }
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootText)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must name an existing directory.'
    }

    $noticePath = [System.IO.Path]::Combine($rootPath, 'notice.txt')
    if (-not [System.IO.File]::Exists($noticePath)) {
        throw 'notice.txt does not exist.'
    }

    $fileBytes = [System.IO.File]::ReadAllBytes($noticePath)
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $sourceText = $strictUtf8.GetString($fileBytes)

    if ($sourceText.IndexOf([char]0) -ge 0) {
        throw 'notice.txt must not contain NUL.'
    }

    $matchCount = 0
    $cursor = 0
    $matchIndex = $sourceText.IndexOf($oldText, $cursor, [System.StringComparison]::Ordinal)
    while ($matchIndex -ge 0) {
        $matchCount++
        if ($matchCount -gt 2) {
            break
        }
        $cursor = $matchIndex + $oldText.Length
        $matchIndex = $sourceText.IndexOf($oldText, $cursor, [System.StringComparison]::Ordinal)
    }

    if ($matchCount -ne 2) {
        throw ('Expected exactly two non-overlapping matches; found {0}.' -f $matchCount)
    }

    $builder = New-Object System.Text.StringBuilder
    $cursor = 0
    for ($matchNumber = 0; $matchNumber -lt 2; $matchNumber++) {
        $matchIndex = $sourceText.IndexOf($oldText, $cursor, [System.StringComparison]::Ordinal)
        $null = $builder.Append($sourceText, $cursor, $matchIndex - $cursor)
        $null = $builder.Append($newText)
        $cursor = $matchIndex + $oldText.Length
    }
    $null = $builder.Append($sourceText, $cursor, $sourceText.Length - $cursor)

    $updatedText = $builder.ToString()
    $outputBytes = $strictUtf8.GetBytes($updatedText)
    [System.IO.File]::WriteAllBytes($noticePath, $outputBytes)
    exit 0
}
catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
