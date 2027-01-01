try {
    if ($args.Count -ne 3) {
        throw 'Expected exactly three positional arguments: ROOT OLD NEW.'
    }

    $rootText = [string]$args[0]
    $oldText = [string]$args[1]
    $newText = [string]$args[2]

    if ([string]::IsNullOrEmpty($rootText)) {
        throw 'ROOT must be a nonempty directory path.'
    }
    if ([string]::IsNullOrEmpty($oldText)) {
        throw 'OLD must be nonempty.'
    }

    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    [byte[]]$oldBytes = $strictUtf8.GetBytes($oldText)
    [byte[]]$newBytes = $strictUtf8.GetBytes($newText)

    $rootPath = [System.IO.Path]::GetFullPath($rootText)
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT is not a directory.'
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $messagePath = [System.IO.Path]::Combine($rootPath, 'message.txt')
    $messageAttributes = [System.IO.File]::GetAttributes($messagePath)
    if (($messageAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'message.txt is not a regular file.'
    }
    if (($messageAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'message.txt must not be a link.'
    }
    if (($messageAttributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
        throw 'message.txt is read-only.'
    }

    [byte[]]$fileBytes = [System.IO.File]::ReadAllBytes($messagePath)
    [void]$strictUtf8.GetString($fileBytes)

    $matchCount = 0
    $matchOffset = -1
    $scanOffset = 0
    $lastStart = $fileBytes.Length - $oldBytes.Length
    while ($scanOffset -le $lastStart) {
        $isMatch = $true
        for ($byteIndex = 0; $byteIndex -lt $oldBytes.Length; $byteIndex++) {
            if ($fileBytes[$scanOffset + $byteIndex] -ne $oldBytes[$byteIndex]) {
                $isMatch = $false
                break
            }
        }
        if ($isMatch) {
            $matchCount++
            if ($matchCount -eq 1) {
                $matchOffset = $scanOffset
            }
            $scanOffset += $oldBytes.Length
        }
        else {
            $scanOffset++
        }
    }

    if ($matchCount -ne 1) {
        throw "Expected exactly one nonoverlapping occurrence of OLD; found $matchCount."
    }

    $newLengthLong = [long]$fileBytes.Length - [long]$oldBytes.Length + [long]$newBytes.Length
    if ($newLengthLong -gt [int]::MaxValue) {
        throw 'The resulting file is too large to process.'
    }
    [byte[]]$resultBytes = [byte[]]::new([int]$newLengthLong)
    $suffixOffset = $matchOffset + $oldBytes.Length
    $suffixLength = $fileBytes.Length - $suffixOffset
    [System.Array]::Copy($fileBytes, 0, $resultBytes, 0, $matchOffset)
    [System.Array]::Copy($newBytes, 0, $resultBytes, $matchOffset, $newBytes.Length)
    [System.Array]::Copy($fileBytes, $suffixOffset, $resultBytes, $matchOffset + $newBytes.Length, $suffixLength)

    [System.IO.File]::WriteAllBytes($messagePath, $resultBytes)
    exit 0
}
catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
