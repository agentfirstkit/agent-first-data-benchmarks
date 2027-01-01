$ErrorActionPreference = 'Stop'

try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one positional argument: ROOT.'
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootArgument)) {
        throw 'ROOT must be a non-empty directory path.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT is not a directory.'
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a symbolic link or reparse point.'
    }

    $dataPath = [System.IO.Path]::Combine($rootPath, 'data')
    if (-not [System.IO.Directory]::Exists($dataPath)) {
        throw 'ROOT/data is missing or is not a directory.'
    }
    $dataAttributes = [System.IO.File]::GetAttributes($dataPath)
    if (($dataAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT/data is not a directory.'
    }
    if (($dataAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT/data must not be a symbolic link or reparse point.'
    }

    $outputPath = [System.IO.Path]::Combine($rootPath, 'inventory.json')
    if ([System.IO.Directory]::Exists($outputPath)) {
        throw 'ROOT/inventory.json must not be a directory.'
    }
    if ([System.IO.File]::Exists($outputPath)) {
        $outputAttributes = [System.IO.File]::GetAttributes($outputPath)
        if (($outputAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'ROOT/inventory.json must not be a symbolic link or reparse point.'
        }
    }

    $filePaths = New-Object 'System.Collections.Generic.List[string]'
    $pendingDirectories = New-Object 'System.Collections.Generic.Stack[System.Tuple[string,string]]'
    $pendingDirectories.Push([System.Tuple[string,string]]::new($dataPath, [string]::Empty))

    while ($pendingDirectories.Count -gt 0) {
        $currentDirectory = $pendingDirectories.Pop()
        $currentFullPath = [string]$currentDirectory.Item1
        $currentRelativePath = [string]$currentDirectory.Item2

        foreach ($entryPath in [System.IO.Directory]::GetFileSystemEntries($currentFullPath)) {
            $entryAttributes = [System.IO.File]::GetAttributes($entryPath)
            if (($entryAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw 'The data tree must not contain symbolic links or reparse points.'
            }

            $entryName = [System.IO.Path]::GetFileName($entryPath)
            if (($entryAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
                $relativeDirectoryPath = if ($currentRelativePath.Length -eq 0) {
                    $entryName
                } else {
                    $currentRelativePath + '/' + $entryName
                }
                $pendingDirectories.Push([System.Tuple[string,string]]::new($entryPath, $relativeDirectoryPath))
            } elseif ($entryName.EndsWith('.txt', [System.StringComparison]::Ordinal)) {
                $relativeFilePath = if ($currentRelativePath.Length -eq 0) {
                    $entryName
                } else {
                    $currentRelativePath + '/' + $entryName
                }
                $filePaths.Add($relativeFilePath)
            }
        }
    }

    $filePaths.Sort([System.StringComparer]::Ordinal)
    $jsonText = ConvertTo-Json -InputObject ([string[]]$filePaths.ToArray()) -Depth 2 -Compress
    $utf8WithoutBom = New-Object System.Text.UTF8Encoding($false)
    $jsonBytes = $utf8WithoutBom.GetBytes([string]$jsonText)

    [System.IO.File]::WriteAllBytes($outputPath, $jsonBytes)
    exit 0
} catch {
    [System.Console]::Error.WriteLine('solution.ps1: ' + $_.Exception.Message)
    exit 1
}
