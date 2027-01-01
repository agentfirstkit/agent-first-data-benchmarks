try {
    $scriptArguments = $args
    if ($scriptArguments.Count -ne 3) {
        throw 'Expected exactly three positional arguments: ROOT OLD NEW.'
    }

    $rootArgument = [string]$scriptArguments[0]
    $oldText = [string]$scriptArguments[1]
    $newText = [string]$scriptArguments[2]

    if ([string]::IsNullOrEmpty($rootArgument)) {
        throw 'ROOT must be a nonempty directory path.'
    }
    if ([string]::IsNullOrEmpty($oldText)) {
        throw 'OLD must be nonempty.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT is not an existing directory.'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $notesPath = [System.IO.Path]::Combine($rootPath, 'notes.txt')
    if (-not [System.IO.File]::Exists($notesPath)) {
        throw 'ROOT must contain a regular notes.txt file.'
    }
    $notesAttributes = [System.IO.File]::GetAttributes($notesPath)
    if (($notesAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or
        ($notesAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'notes.txt must be a regular file, not a link.'
    }

    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $oldBytes = $strictUtf8.GetBytes($oldText)
    $newBytes = $strictUtf8.GetBytes($newText)
    if ($oldBytes.Length -eq 0) {
        throw 'OLD must encode to a nonempty UTF-8 sequence.'
    }

    $sourceBytes = [System.IO.File]::ReadAllBytes($notesPath)
    $null = $strictUtf8.GetString($sourceBytes)

    $matchCount = 0
    $matchOffset = -1
    $lastStart = $sourceBytes.Length - $oldBytes.Length
    if ($lastStart -ge 0) {
        for ($scanOffset = 0; $scanOffset -le $lastStart; $scanOffset++) {
            $sameBytes = $true
            for ($byteIndex = 0; $byteIndex -lt $oldBytes.Length; $byteIndex++) {
                if ($sourceBytes[$scanOffset + $byteIndex] -ne $oldBytes[$byteIndex]) {
                    $sameBytes = $false
                    break
                }
            }
            if ($sameBytes) {
                $matchCount++
                if ($matchCount -eq 1) {
                    $matchOffset = $scanOffset
                } else {
                    break
                }
            }
        }
    }
    if ($matchCount -eq 0) {
        throw 'OLD was not found in notes.txt.'
    }
    if ($matchCount -ne 1) {
        throw 'OLD occurs more than once in notes.txt.'
    }

    $resultLength = [long]$sourceBytes.Length - [long]$oldBytes.Length + [long]$newBytes.Length
    if ($resultLength -gt [int]::MaxValue) {
        throw 'The resulting file is too large.'
    }
    $resultBytes = [byte[]][System.Array]::CreateInstance([byte], [int]$resultLength)
    $prefixLength = $matchOffset
    $suffixOffset = $matchOffset + $oldBytes.Length
    $suffixLength = $sourceBytes.Length - $suffixOffset
    if ($prefixLength -gt 0) {
        [System.Buffer]::BlockCopy($sourceBytes, 0, $resultBytes, 0, $prefixLength)
    }
    if ($newBytes.Length -gt 0) {
        [System.Buffer]::BlockCopy($newBytes, 0, $resultBytes, $prefixLength, $newBytes.Length)
    }
    if ($suffixLength -gt 0) {
        [System.Buffer]::BlockCopy($sourceBytes, $suffixOffset, $resultBytes, $prefixLength + $newBytes.Length, $suffixLength)
    }

    [System.IO.File]::WriteAllBytes($notesPath, $resultBytes)
    exit 0
}
catch {
    [System.Console]::Error.WriteLine('solution.ps1: ' + $_.Exception.Message)
    exit 1
}
