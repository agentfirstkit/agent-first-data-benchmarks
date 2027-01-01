$ErrorActionPreference = 'Stop'

function Get-LiteralAttributes {
    param([string]$LiteralPath)

    try {
        return [System.IO.File]::GetAttributes($LiteralPath)
    }
    catch {
        $exceptionRef = $_.Exception
        while ($null -ne $exceptionRef) {
            if (($exceptionRef -is [System.IO.FileNotFoundException]) -or
                ($exceptionRef -is [System.IO.DirectoryNotFoundException])) {
                return $null
            }
            $exceptionRef = $exceptionRef.InnerException
        }
        throw
    }
}

function Assert-RegularDirectory {
    param(
        [string]$LiteralPath,
        [string]$Label
    )

    $attributesValue = Get-LiteralAttributes $LiteralPath
    if ($null -eq $attributesValue) {
        throw "$Label is missing."
    }
    if (($attributesValue -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "$Label is not a regular directory."
    }
    if (($attributesValue -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw "$Label is not a directory."
    }
}

function Assert-RegularFile {
    param(
        [string]$LiteralPath,
        [string]$Label
    )

    $attributesValue = Get-LiteralAttributes $LiteralPath
    if ($null -eq $attributesValue) {
        throw "$Label is missing."
    }
    if (($attributesValue -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "$Label is not a regular file."
    }
    if (($attributesValue -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw "$Label is not a regular file."
    }
}

function ConvertTo-Win32LiteralPath {
    param([string]$FullPathValue)

    if ($FullPathValue.StartsWith('\\?\')) {
        return $FullPathValue
    }
    if ($FullPathValue.StartsWith('\\')) {
        return '\\?\UNC\' + $FullPathValue.Substring(2)
    }
    return '\\?\' + $FullPathValue
}

function Join-LiteralChild {
    param(
        [string]$ParentLiteral,
        [string]$ChildName
    )

    if ($ParentLiteral.EndsWith('\') -or $ParentLiteral.EndsWith('/')) {
        return $ParentLiteral + $ChildName
    }
    return $ParentLiteral + '\' + $ChildName
}

try {
    if ($args.Count -ne 1) {
        throw 'Exactly one ROOT argument is required.'
    }

    $rootRaw = $args[0]
    if ($null -eq $rootRaw) {
        throw 'ROOT is empty.'
    }
    $rootText = [string]$rootRaw
    if ($rootText.Length -eq 0) {
        throw 'ROOT is empty.'
    }

    $rootFull = [System.IO.Path]::GetFullPath($rootText)
    if ($rootFull.Length -gt 3) {
        $rootFull = $rootFull.TrimEnd([char[]]@('\', '/'))
    }

    $rootLiteral = ConvertTo-Win32LiteralPath $rootFull
    $listLiteral = Join-LiteralChild $rootLiteral 'list.txt'
    $srcLiteral = Join-LiteralChild $rootLiteral 'src'
    $outLiteral = Join-LiteralChild $rootLiteral 'out'

    Assert-RegularDirectory $rootLiteral 'ROOT'
    Assert-RegularFile $listLiteral 'list.txt'
    Assert-RegularDirectory $srcLiteral 'src'
    Assert-RegularDirectory $outLiteral 'out'

    $listBytes = [System.IO.File]::ReadAllBytes($listLiteral)
    $byteOffset = 0
    if (($listBytes.Length -ge 3) -and
        ($listBytes[0] -eq 0xEF) -and
        ($listBytes[1] -eq 0xBB) -and
        ($listBytes[2] -eq 0xBF)) {
        $byteOffset = 3
    }

    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $listText = $strictUtf8.GetString($listBytes, $byteOffset, $listBytes.Length - $byteOffset)

    $rawLines = [System.Collections.Generic.List[string]]::new()
    $textLength = $listText.Length
    $scanIndex = 0
    $segmentStart = 0

    while ($scanIndex -lt $textLength) {
        $currentChar = $listText[$scanIndex]
        if ($currentChar -eq [char]13) {
            if (($scanIndex + 1) -lt $textLength -and $listText[$scanIndex + 1] -eq [char]10) {
                $rawLines.Add($listText.Substring($segmentStart, $scanIndex - $segmentStart))
                $scanIndex += 2
                $segmentStart = $scanIndex
                continue
            }
            throw 'list.txt contains an invalid line ending.'
        }
        elseif ($currentChar -eq [char]10) {
            $rawLines.Add($listText.Substring($segmentStart, $scanIndex - $segmentStart))
            $scanIndex += 1
            $segmentStart = $scanIndex
            continue
        }
        $scanIndex += 1
    }

    if ($segmentStart -lt $textLength) {
        $rawLines.Add($listText.Substring($segmentStart, $textLength - $segmentStart))
    }

    $entries = [System.Collections.Generic.List[string]]::new()
    $seenNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $invalidNameChars = [System.IO.Path]::GetInvalidFileNameChars()

    foreach ($lineText in $rawLines) {
        if ($lineText.Length -eq 0) {
            continue
        }
        if (($lineText -eq '.') -or ($lineText -eq '..')) {
            throw 'list.txt contains a dot entry.'
        }
        if (($lineText.IndexOf([char]'/') -ge 0) -or ($lineText.IndexOf([char]'\') -ge 0)) {
            throw 'list.txt contains a path separator.'
        }
        if ($lineText.IndexOfAny($invalidNameChars) -ge 0) {
            throw 'list.txt contains an invalid file name.'
        }
        if (-not $seenNames.Add($lineText)) {
            throw 'list.txt contains a repeated name.'
        }
        $entries.Add($lineText)
    }

    $outExistingEntries = $null
    if ($entries.Count -gt 0) {
        $outExistingEntries = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($existingPath in [System.IO.Directory]::GetFileSystemEntries($outLiteral)) {
            [void]$outExistingEntries.Add($existingPath)
        }
    }

    $sourceLiterals = [System.Collections.Generic.List[string]]::new()
    $targetLiterals = [System.Collections.Generic.List[string]]::new()

    foreach ($leafName in $entries) {
        $sourceLiteral = $srcLiteral + '\' + $leafName
        $targetLiteral = $outLiteral + '\' + $leafName

        $sourceAttributes = Get-LiteralAttributes $sourceLiteral
        if ($null -eq $sourceAttributes) {
            throw "Missing source file: $leafName"
        }
        if (($sourceAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Source is not a regular file: $leafName"
        }
        if (($sourceAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
            throw "Source is not a regular file: $leafName"
        }

        if ($outExistingEntries.Contains($targetLiteral)) {
            throw "Target already exists: $leafName"
        }
        $targetAttributes = Get-LiteralAttributes $targetLiteral
        if ($null -ne $targetAttributes) {
            throw "Target already exists: $leafName"
        }

        $sourceLiterals.Add($sourceLiteral)
        $targetLiterals.Add($targetLiteral)
    }

    $createdTargets = [System.Collections.Generic.List[string]]::new()
    try {
        $copyIndex = 0
        while ($copyIndex -lt $sourceLiterals.Count) {
            $sourceLiteral = $sourceLiterals[$copyIndex]
            $targetLiteral = $targetLiterals[$copyIndex]
            $createdTargets.Add($targetLiteral)
            [System.IO.File]::Copy($sourceLiteral, $targetLiteral, $false)
            $copyIndex += 1
        }
    }
    catch {
        for ($rollbackIndex = $createdTargets.Count - 1; $rollbackIndex -ge 0; $rollbackIndex--) {
            $rolledBackPath = $createdTargets[$rollbackIndex]
            try {
                $rolledBackAttributes = Get-LiteralAttributes $rolledBackPath
                if ($null -ne $rolledBackAttributes) {
                    if (($rolledBackAttributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                        $writeableAttributes = $rolledBackAttributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)
                        [System.IO.File]::SetAttributes($rolledBackPath, $writeableAttributes)
                    }
                    [System.IO.File]::Delete($rolledBackPath)
                }
            }
            catch {
            }
        }
        throw
    }

    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
