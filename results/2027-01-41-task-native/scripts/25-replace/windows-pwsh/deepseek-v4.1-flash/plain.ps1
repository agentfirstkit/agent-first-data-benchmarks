$ErrorActionPreference = 'Stop'

try {
    if (@($args).Count -ne 3) {
        throw 'Usage: solution.ps1 ROOT OLD NEW'
    }

    $rootArg = $args[0]
    $oldArg = $args[1]
    $newArg = $args[2]

    if (($rootArg -isnot [string]) -or ($oldArg -isnot [string]) -or ($newArg -isnot [string])) {
        throw 'Arguments must be strings.'
    }
    if ([string]::IsNullOrEmpty($rootArg)) {
        throw 'ROOT must be nonempty.'
    }
    if ([string]::IsNullOrEmpty($oldArg)) {
        throw 'OLD must be nonempty.'
    }

    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootPath = [System.IO.Path]::GetFullPath($rootArg)
    } else {
        $basePath = $PWD.ProviderPath
        if ([string]::IsNullOrEmpty($basePath)) {
            throw 'Unable to resolve the current directory.'
        }
        $rootPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($basePath, $rootArg))
    }

    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT is not an existing directory.'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $notesPath = [System.IO.Path]::Combine($rootPath, 'notes.txt')
    if (-not [System.IO.File]::Exists($notesPath)) {
        throw 'notes.txt is missing.'
    }
    $notesAttributes = [System.IO.File]::GetAttributes($notesPath)
    if ((($notesAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) -or
        (($notesAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'notes.txt is not a regular file.'
    }

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $fileBytes = [System.IO.File]::ReadAllBytes($notesPath)

    try {
        [void]$strictUtf8.GetString($fileBytes)
    } catch {
        throw 'notes.txt is not valid UTF-8.'
    }

    try {
        $oldBytes = $strictUtf8.GetBytes($oldArg)
        $newBytes = $strictUtf8.GetBytes($newArg)
    } catch {
        throw 'OLD or NEW is not valid Unicode.'
    }

    $oldLength = $oldBytes.Length
    $fileLength = $fileBytes.Length
    $matchIndex = -1

    if ($oldLength -le $fileLength) {
        $lastPossible = $fileLength - $oldLength
        $searchFrom = 0
        while ($searchFrom -le $lastPossible) {
            $candidate = [System.Array]::IndexOf($fileBytes, [object]$oldBytes[0], $searchFrom)
            if (($candidate -lt 0) -or ($candidate -gt $lastPossible)) {
                break
            }

            $isMatch = $true
            for ($byteOffset = 1; $byteOffset -lt $oldLength; $byteOffset++) {
                if ($fileBytes[$candidate + $byteOffset] -ne $oldBytes[$byteOffset]) {
                    $isMatch = $false
                    break
                }
            }

            if ($isMatch) {
                if ($matchIndex -ne -1) {
                    throw 'OLD occurs more than once in notes.txt.'
                }
                $matchIndex = $candidate
            }

            $searchFrom = $candidate + 1
        }
    }

    if ($matchIndex -lt 0) {
        throw 'OLD was not found in notes.txt.'
    }

    $suffixStart = $matchIndex + $oldLength
    $suffixLength = $fileLength - $suffixStart
    $resultLength = $fileLength - $oldLength + $newBytes.Length
    $resultBytes = New-Object byte[] $resultLength

    if ($matchIndex -gt 0) {
        [System.Buffer]::BlockCopy($fileBytes, 0, $resultBytes, 0, $matchIndex)
    }
    if ($newBytes.Length -gt 0) {
        [System.Buffer]::BlockCopy($newBytes, 0, $resultBytes, $matchIndex, $newBytes.Length)
    }
    if ($suffixLength -gt 0) {
        [System.Buffer]::BlockCopy($fileBytes, $suffixStart, $resultBytes, $matchIndex + $newBytes.Length, $suffixLength)
    }

    [System.IO.File]::WriteAllBytes($notesPath, $resultBytes)
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}

exit 0
