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
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT does not exist or is not a directory.'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $buildPath = [System.IO.Path]::Combine($rootPath, 'build')
    $stagePath = [System.IO.Path]::Combine($rootPath, 'stage')
    if (-not [System.IO.Directory]::Exists($buildPath)) {
        throw 'ROOT/build does not exist or is not a directory.'
    }
    if (-not [System.IO.Directory]::Exists($stagePath)) {
        throw 'ROOT/stage does not exist or is not a directory.'
    }
    $buildAttributes = [System.IO.File]::GetAttributes($buildPath)
    $stageAttributes = [System.IO.File]::GetAttributes($stagePath)
    if (($buildAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT/build must not be a link.'
    }
    if (($stageAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT/stage must not be a link.'
    }

    $zipPaths = New-Object 'System.Collections.Generic.List[string]'
    $directoryStack = New-Object 'System.Collections.Generic.Stack[string]'
    $directoryStack.Push($buildPath)

    while ($directoryStack.Count -gt 0) {
        $currentDirectory = $directoryStack.Pop()
        foreach ($entryPath in [System.IO.Directory]::GetFileSystemEntries($currentDirectory)) {
            $entryAttributes = [System.IO.File]::GetAttributes($entryPath)
            if (($entryAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw ('Links are not allowed under ROOT/build: ' + $entryPath)
            }
            if (($entryAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
                $directoryStack.Push($entryPath)
            }
            elseif (($entryAttributes -band [System.IO.FileAttributes]::Device) -ne 0) {
                throw ('A non-regular entry was found under ROOT/build: ' + $entryPath)
            }
            elseif ([System.IO.Path]::GetFileName($entryPath).EndsWith('.zip', [System.StringComparison]::Ordinal)) {
                $zipPaths.Add($entryPath)
            }
        }
    }

    if ($zipPaths.Count -ne 2) {
        throw ('Expected exactly two regular files ending in literal .zip under ROOT/build; found ' + $zipPaths.Count + '.')
    }

    $seenNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $destinationPaths = New-Object 'System.Collections.Generic.List[string]'
    foreach ($sourcePath in $zipPaths) {
        $baseName = [System.IO.Path]::GetFileName($sourcePath)
        if (-not $seenNames.Add($baseName)) {
            throw ('Duplicate destination basename: ' + $baseName)
        }
        $destinationPaths.Add([System.IO.Path]::Combine($stagePath, $baseName))
    }

    $stageEntries = [System.IO.Directory]::GetFileSystemEntries($stagePath)
    foreach ($stageEntry in $stageEntries) {
        $stageEntryAttributes = [System.IO.File]::GetAttributes($stageEntry)
        if (($stageEntryAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            $stageEntryName = [System.IO.Path]::GetFileName($stageEntry)
            foreach ($destinationPath in $destinationPaths) {
                if ([System.StringComparer]::OrdinalIgnoreCase.Equals($stageEntryName, [System.IO.Path]::GetFileName($destinationPath))) {
                    throw ('Destination is a link and already exists: ' + $destinationPath)
                }
            }
        }
        $stageEntryName = [System.IO.Path]::GetFileName($stageEntry)
        foreach ($destinationPath in $destinationPaths) {
            if ([System.StringComparer]::OrdinalIgnoreCase.Equals($stageEntryName, [System.IO.Path]::GetFileName($destinationPath))) {
                throw ('Destination already exists: ' + $destinationPath)
            }
        }
    }

    # Read both sources before creating either destination.
    $sourceBytes = New-Object 'System.Collections.Generic.List[byte[]]'
    foreach ($sourcePath in $zipPaths) {
        $sourceBytes.Add([System.IO.File]::ReadAllBytes($sourcePath))
    }

    $createdDestinations = New-Object 'System.Collections.Generic.List[string]'
    try {
        for ($index = 0; $index -lt $destinationPaths.Count; $index++) {
            $destinationPath = $destinationPaths[$index]
            $destinationStream = [System.IO.File]::Open(
                $destinationPath,
                [System.IO.FileMode]::CreateNew,
                [System.IO.FileAccess]::Write,
                [System.IO.FileShare]::None
            )
            $createdDestinations.Add($destinationPath)
            try {
                $bytesToWrite = $sourceBytes[$index]
                $destinationStream.Write($bytesToWrite, 0, $bytesToWrite.Length)
                $destinationStream.Flush()
            }
            finally {
                $destinationStream.Dispose()
            }
        }
    }
    catch {
        $writeFailure = $_
        foreach ($createdPath in $createdDestinations) {
            try {
                [System.IO.File]::Delete($createdPath)
            }
            catch {
                # Preserve the original failure; cleanup is best-effort.
            }
        }
        throw $writeFailure
    }

    [System.Console]::WriteLine('Staged exactly two ZIP files.')
    exit 0
}
catch {
    $failure = $_
    [System.Console]::Error.WriteLine('solution.ps1: ' + $failure.Exception.Message)
    exit 1
}
