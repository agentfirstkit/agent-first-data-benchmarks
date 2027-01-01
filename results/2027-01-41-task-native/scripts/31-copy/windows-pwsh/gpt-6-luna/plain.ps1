$ErrorActionPreference = 'Stop'

function Get-ExistingAttributes {
    param([string] $LiteralPath)
    try {
        return [System.IO.File]::GetAttributes($LiteralPath)
    }
    catch [System.IO.FileNotFoundException] {
        return $null
    }
    catch [System.IO.DirectoryNotFoundException] {
        return $null
    }
}

function Assert-DirectoryWithoutLink {
    param([string] $LiteralPath)
    $entryAttributes = Get-ExistingAttributes -LiteralPath $LiteralPath
    if ($null -eq $entryAttributes) {
        throw 'A required directory does not exist.'
    }
    if ((($entryAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) -or
        (($entryAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'A required directory is not a regular directory.'
    }
}

function Assert-RegularFileWithoutLink {
    param([string] $LiteralPath)
    $entryAttributes = Get-ExistingAttributes -LiteralPath $LiteralPath
    if ($null -eq $entryAttributes) {
        throw 'A required file does not exist.'
    }
    if ((($entryAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) -or
        (($entryAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) -or
        (($entryAttributes -band [System.IO.FileAttributes]::Device) -ne 0)) {
        throw 'A required file is not a regular file.'
    }
}

if ($args.Count -ne 1) {
    [System.Console]::Error.WriteLine('Usage: solution.ps1 ROOT')
    exit 1
}

$tempPaths = New-Object 'System.Collections.Generic.List[string]'
$committedPaths = New-Object 'System.Collections.Generic.List[string]'
$operationSucceeded = $false

try {
    $rootInput = [string] $args[0]
    if ([string]::IsNullOrEmpty($rootInput)) {
        throw 'ROOT must not be empty.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootInput)
    if ($rootPath.StartsWith('\\', [System.StringComparison]::Ordinal)) {
        throw 'Network and device paths are not supported.'
    }

    # Reject reparse points in ROOT and every existing ancestor of ROOT.
    $directoryCursor = New-Object System.IO.DirectoryInfo($rootPath)
    while ($null -ne $directoryCursor) {
        $cursorAttributes = Get-ExistingAttributes -LiteralPath $directoryCursor.FullName
        if ($null -eq $cursorAttributes -or
            (($cursorAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) -or
            (($cursorAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
            throw 'ROOT or one of its ancestors is missing or is a link.'
        }
        $directoryCursor = $directoryCursor.Parent
    }

    $sourceDirectory = [System.IO.Path]::Combine($rootPath, 'src')
    $outputDirectory = [System.IO.Path]::Combine($rootPath, 'out')
    $listPath = [System.IO.Path]::Combine($rootPath, 'list.txt')
    Assert-DirectoryWithoutLink -LiteralPath $sourceDirectory
    Assert-DirectoryWithoutLink -LiteralPath $outputDirectory
    Assert-RegularFileWithoutLink -LiteralPath $listPath

    $listBytes = [System.IO.File]::ReadAllBytes($listPath)
    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    $byteOffset = 0
    if (($listBytes.Length -ge 3) -and ($listBytes[0] -eq 0xEF) -and
        ($listBytes[1] -eq 0xBB) -and ($listBytes[2] -eq 0xBF)) {
        $byteOffset = 3
    }
    $listText = $utf8Strict.GetString($listBytes, $byteOffset, $listBytes.Length - $byteOffset)

    $names = New-Object 'System.Collections.Generic.List[string]'
    $seenNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $lineStart = 0
    for ($characterIndex = 0; $characterIndex -lt $listText.Length; $characterIndex++) {
        if ($listText[$characterIndex] -eq [char] 10) {
            $lineEnd = $characterIndex
            if (($lineEnd -gt $lineStart) -and ($listText[$lineEnd - 1] -eq [char] 13)) {
                $lineEnd--
            }
            $lineLength = $lineEnd - $lineStart
            if ($lineLength -gt 0) {
                $leafName = $listText.Substring($lineStart, $lineLength)
                $names.Add($leafName)
            }
            $lineStart = $characterIndex + 1
        }
    }
    if ($lineStart -lt $listText.Length) {
        $names.Add($listText.Substring($lineStart))
    }

    $invalidFileNameCharacters = [System.IO.Path]::GetInvalidFileNameChars()
    $sourcePaths = New-Object 'System.Collections.Generic.List[string]'
    $targetPaths = New-Object 'System.Collections.Generic.List[string]'
    foreach ($leafName in $names) {
        if (($leafName -eq '.') -or ($leafName -eq '..') -or
            ($leafName.IndexOf('/') -ge 0) -or ($leafName.IndexOf([char] 92) -ge 0) -or
            ($leafName.IndexOfAny($invalidFileNameCharacters) -ge 0)) {
            throw 'The list contains an invalid leaf filename.'
        }
        if (-not $seenNames.Add($leafName)) {
            throw 'The list contains a repeated filename.'
        }

        $sourcePath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($sourceDirectory, $leafName))
        $targetPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($outputDirectory, $leafName))
        if ((-not $sourcePath.StartsWith(($sourceDirectory.TrimEnd([char] 92) + [System.IO.Path]::DirectorySeparatorChar), [System.StringComparison]::OrdinalIgnoreCase)) -or
            (-not $targetPath.StartsWith(($outputDirectory.TrimEnd([char] 92) + [System.IO.Path]::DirectorySeparatorChar), [System.StringComparison]::OrdinalIgnoreCase))) {
            throw 'A filename resolves outside its required directory.'
        }

        Assert-RegularFileWithoutLink -LiteralPath $sourcePath
        $targetAttributes = Get-ExistingAttributes -LiteralPath $targetPath
        if ($null -ne $targetAttributes) {
            throw 'A target already exists.'
        }

        $sourcePaths.Add($sourcePath)
        $targetPaths.Add($targetPath)
    }

    # Stage every byte-for-byte copy only after all input has been validated.
    for ($fileIndex = 0; $fileIndex -lt $sourcePaths.Count; $fileIndex++) {
        $stagedPath = $null
        for ($attempt = 0; $attempt -lt 100; $attempt++) {
            $stagedName = '.copy-stage-' + [System.IO.Path]::GetRandomFileName()
            $candidatePath = [System.IO.Path]::Combine($outputDirectory, $stagedName)
            if ($null -eq (Get-ExistingAttributes -LiteralPath $candidatePath)) {
                $stagedPath = $candidatePath
                break
            }
        }
        if ($null -eq $stagedPath) {
            throw 'Could not reserve a staging filename.'
        }
        $tempPaths.Add($stagedPath)
        [System.IO.File]::Copy($sourcePaths[$fileIndex], $stagedPath, $false)
    }

    for ($fileIndex = 0; $fileIndex -lt $targetPaths.Count; $fileIndex++) {
        [System.IO.File]::Move($tempPaths[$fileIndex], $targetPaths[$fileIndex])
        $committedPaths.Add($targetPaths[$fileIndex])
    }
    $operationSucceeded = $true
}
catch {
    for ($cleanupIndex = $committedPaths.Count - 1; $cleanupIndex -ge 0; $cleanupIndex--) {
        try {
            [System.IO.File]::Delete($committedPaths[$cleanupIndex])
        }
        catch {
        }
    }
    for ($cleanupIndex = 0; $cleanupIndex -lt $tempPaths.Count; $cleanupIndex++) {
        try {
            [System.IO.File]::Delete($tempPaths[$cleanupIndex])
        }
        catch {
        }
    }
    [System.Console]::Error.WriteLine('solution.ps1: validation or file operation failed.')
    exit 1
}

if ($operationSucceeded) {
    exit 0
}
exit 1
