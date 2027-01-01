$ErrorActionPreference = 'Stop'

if ($args.Length -ne 1) {
    [Console]::Error.WriteLine('Usage: solution.ps1 ROOT')
    exit 2
}

$rootArg = $args[0]
if ($null -eq $rootArg) {
    [Console]::Error.WriteLine('Invalid ROOT path.')
    exit 1
}
$rootArgText = [string]$rootArg
if ($rootArgText.Length -eq 0) {
    [Console]::Error.WriteLine('Invalid ROOT path.')
    exit 1
}

try {
    $rootFull = [System.IO.Path]::GetFullPath($rootArgText)
} catch {
    [Console]::Error.WriteLine('Invalid ROOT path.')
    exit 1
}

$directoryFlag = [int][System.IO.FileAttributes]::Directory
$reparseFlag = [int][System.IO.FileAttributes]::ReparsePoint
$readOnlyFlag = [int][System.IO.FileAttributes]::ReadOnly

try {
    $rootAttrValue = [int][System.IO.File]::GetAttributes($rootFull)
} catch {
    [Console]::Error.WriteLine('ROOT does not exist or is not accessible.')
    exit 1
}
if (($rootAttrValue -band $directoryFlag) -eq 0) {
    [Console]::Error.WriteLine('ROOT is not a directory.')
    exit 1
}
if (($rootAttrValue -band $reparseFlag) -ne 0) {
    [Console]::Error.WriteLine('ROOT must not be a symbolic link or reparse point.')
    exit 1
}

$dataFull = [System.IO.Path]::Combine($rootFull, 'data')
try {
    $dataAttrValue = [int][System.IO.File]::GetAttributes($dataFull)
} catch {
    [Console]::Error.WriteLine('data/ is missing or is not accessible.')
    exit 1
}
if (($dataAttrValue -band $directoryFlag) -eq 0) {
    [Console]::Error.WriteLine('data/ is not a directory.')
    exit 1
}
if (($dataAttrValue -band $reparseFlag) -ne 0) {
    [Console]::Error.WriteLine('data/ must not be a symbolic link or reparse point.')
    exit 1
}

$outputFull = [System.IO.Path]::Combine($rootFull, 'inventory.json')
$outputExists = $false
try {
    $outputAttrValue = [int][System.IO.File]::GetAttributes($outputFull)
    if (($outputAttrValue -band $directoryFlag) -ne 0) {
        [Console]::Error.WriteLine('inventory.json is a directory.')
        exit 1
    }
    if (($outputAttrValue -band $reparseFlag) -ne 0) {
        [Console]::Error.WriteLine('inventory.json must not be a symbolic link or reparse point.')
        exit 1
    }
    if (($outputAttrValue -band $readOnlyFlag) -ne 0) {
        [Console]::Error.WriteLine('inventory.json is read-only.')
        exit 1
    }
    $outputExists = $true
} catch [System.IO.FileNotFoundException] {
    $outputExists = $false
} catch [System.IO.DirectoryNotFoundException] {
    $outputExists = $false
} catch {
    [Console]::Error.WriteLine('inventory.json path is not accessible.')
    exit 1
}

$relativePaths = New-Object 'System.Collections.Generic.List[string]'
$directoriesToVisit = New-Object 'System.Collections.Generic.Stack[string]'
$directoriesToVisit.Push($dataFull)

while ($directoriesToVisit.Count -gt 0) {
    $currentDirectory = $directoriesToVisit.Pop()
    try {
        $entryPaths = [System.IO.Directory]::GetFileSystemEntries($currentDirectory)
    } catch {
        [Console]::Error.WriteLine('Failed to enumerate a directory under data/.')
        exit 1
    }

    foreach ($entryPath in $entryPaths) {
        try {
            $entryAttrValue = [int][System.IO.File]::GetAttributes($entryPath)
        } catch {
            [Console]::Error.WriteLine('Failed to inspect an entry under data/.')
            exit 1
        }

        if (($entryAttrValue -band $reparseFlag) -ne 0) {
            [Console]::Error.WriteLine('Symbolic links and reparse points are not allowed under data/.')
            exit 1
        }

        if (($entryAttrValue -band $directoryFlag) -ne 0) {
            $directoriesToVisit.Push($entryPath)
        } else {
            $fileName = [System.IO.Path]::GetFileName($entryPath)
            if ($fileName.EndsWith('.txt', [System.StringComparison]::Ordinal)) {
                $relativePath = $entryPath.Substring($dataFull.Length)
                if ($relativePath.StartsWith('\') -or $relativePath.StartsWith('/')) {
                    $relativePath = $relativePath.Substring(1)
                }
                $relativePath = $relativePath.Replace('\', '/')
                [void]$relativePaths.Add($relativePath)
            }
        }
    }
}

$relativePaths.Sort([System.StringComparer]::Ordinal)

$jsonBuilder = New-Object System.Text.StringBuilder
[void]$jsonBuilder.Append('[')
$isFirst = $true
foreach ($relativePath in $relativePaths) {
    if (-not $isFirst) {
        [void]$jsonBuilder.Append(',')
    }
    $isFirst = $false
    [void]$jsonBuilder.Append('"')
    foreach ($character in $relativePath.ToCharArray()) {
        $characterCode = [int]$character
        if ($characterCode -eq 34) {
            [void]$jsonBuilder.Append('\"')
        } elseif ($characterCode -eq 92) {
            [void]$jsonBuilder.Append('\\')
        } elseif ($characterCode -eq 8) {
            [void]$jsonBuilder.Append('\b')
        } elseif ($characterCode -eq 9) {
            [void]$jsonBuilder.Append('\t')
        } elseif ($characterCode -eq 10) {
            [void]$jsonBuilder.Append('\n')
        } elseif ($characterCode -eq 12) {
            [void]$jsonBuilder.Append('\f')
        } elseif ($characterCode -eq 13) {
            [void]$jsonBuilder.Append('\r')
        } elseif ($characterCode -lt 32) {
            [void]$jsonBuilder.Append('\u')
            [void]$jsonBuilder.Append($characterCode.ToString('x4'))
        } else {
            [void]$jsonBuilder.Append($character)
        }
    }
    [void]$jsonBuilder.Append('"')
}
[void]$jsonBuilder.Append(']')
$jsonText = $jsonBuilder.ToString()

$utf8NoBom = New-Object System.Text.UTF8Encoding -ArgumentList $false
$tempFull = [System.IO.Path]::Combine($rootFull, '.inventory.json.tmp.' + [System.Guid]::NewGuid().ToString('N'))
$writeSucceeded = $false
try {
    [System.IO.File]::WriteAllText($tempFull, $jsonText, $utf8NoBom)
    if ($outputExists) {
        [System.IO.File]::Replace($tempFull, $outputFull, [NullString]::Value)
    } else {
        [System.IO.File]::Move($tempFull, $outputFull)
    }
    $writeSucceeded = $true
} catch {
    [Console]::Error.WriteLine('Failed to write inventory.json: ' + $_.Exception.Message)
} finally {
    if ([System.IO.File]::Exists($tempFull)) {
        try {
            [System.IO.File]::Delete($tempFull)
        } catch {
        }
    }
}

if (-not $writeSucceeded) {
    exit 1
}
exit 0
