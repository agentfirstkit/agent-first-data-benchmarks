$ErrorActionPreference = 'Stop'
$exitCode = 1
$createdDestinations = New-Object 'System.Collections.Generic.List[string]'

try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one argument: ROOT.'
    }

    $rootArg = $args[0]
    if ($null -eq $rootArg) {
        throw 'ROOT is missing.'
    }
    if (-not ($rootArg -is [string])) {
        throw 'ROOT must be a string path.'
    }
    if ($rootArg.Length -eq 0) {
        throw 'ROOT is empty.'
    }

    $baseDir = (Get-Location).ProviderPath
    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootCandidate = $rootArg
    } else {
        $rootCandidate = [System.IO.Path]::Combine($baseDir, $rootArg)
    }
    $rootFull = [System.IO.Path]::GetFullPath($rootCandidate)

    if (-not [System.IO.Directory]::Exists($rootFull)) {
        throw 'ROOT does not exist or is not a directory.'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootFull)
    if ((([int]$rootAttributes) -band ([int][System.IO.FileAttributes]::ReparsePoint)) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $buildFull = [System.IO.Path]::Combine($rootFull, 'build')
    $stageFull = [System.IO.Path]::Combine($rootFull, 'stage')

    $requiredDirectories = @($buildFull, $stageFull)
    foreach ($directoryPath in $requiredDirectories) {
        if (-not [System.IO.Directory]::Exists($directoryPath)) {
            throw ('Missing required directory: ' + $directoryPath)
        }
        $directoryAttributes = [System.IO.File]::GetAttributes($directoryPath)
        $directoryAttributeBits = [int]$directoryAttributes
        if (($directoryAttributeBits -band ([int][System.IO.FileAttributes]::Directory)) -eq 0) {
            throw ('Required path is not a directory: ' + $directoryPath)
        }
        if (($directoryAttributeBits -band ([int][System.IO.FileAttributes]::ReparsePoint)) -ne 0) {
            throw ('Required directory must not be a link: ' + $directoryPath)
        }
    }

    $pendingDirectories = New-Object 'System.Collections.Generic.Stack[string]'
    $zipSources = New-Object 'System.Collections.Generic.List[string]'
    $pendingDirectories.Push($buildFull)

    while ($pendingDirectories.Count -gt 0) {
        $currentDirectory = $pendingDirectories.Pop()
        $entries = [System.IO.Directory]::GetFileSystemEntries($currentDirectory)
        foreach ($entryPath in $entries) {
            $entryAttributes = [System.IO.File]::GetAttributes($entryPath)
            $entryAttributeBits = [int]$entryAttributes
            if (($entryAttributeBits -band ([int][System.IO.FileAttributes]::ReparsePoint)) -ne 0) {
                throw ('Links are not permitted under build: ' + $entryPath)
            }
            if (($entryAttributeBits -band ([int][System.IO.FileAttributes]::Directory)) -ne 0) {
                $pendingDirectories.Push($entryPath)
            } else {
                $entryName = [System.IO.Path]::GetFileName($entryPath)
                if ($entryName.EndsWith('.zip', [System.StringComparison]::Ordinal)) {
                    $zipSources.Add($entryPath)
                }
            }
        }
    }

    if ($zipSources.Count -ne 2) {
        throw ('Expected exactly two .zip files under build, found ' + $zipSources.Count + '.')
    }

    $sourceOne = $zipSources[0]
    $sourceTwo = $zipSources[1]
    $basenameOne = [System.IO.Path]::GetFileName($sourceOne)
    $basenameTwo = [System.IO.Path]::GetFileName($sourceTwo)

    if ([string]::IsNullOrEmpty($basenameOne) -or [string]::IsNullOrEmpty($basenameTwo)) {
        throw 'A source file has an empty basename.'
    }
    if ([string]::Equals($basenameOne, $basenameTwo, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw 'Duplicate source basenames are not allowed.'
    }

    $destinationOne = [System.IO.Path]::Combine($stageFull, $basenameOne)
    $destinationTwo = [System.IO.Path]::Combine($stageFull, $basenameTwo)

    $stageEntries = [System.IO.Directory]::GetFileSystemEntries($stageFull)
    foreach ($stageEntry in $stageEntries) {
        $stageEntryName = [System.IO.Path]::GetFileName($stageEntry)
        if ([string]::Equals($stageEntryName, $basenameOne, [System.StringComparison]::OrdinalIgnoreCase) -or
            [string]::Equals($stageEntryName, $basenameTwo, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw ('Destination already exists: ' + $stageEntry)
        }
    }

    if ([System.IO.File]::Exists($destinationOne) -or [System.IO.Directory]::Exists($destinationOne) -or
        [System.IO.File]::Exists($destinationTwo) -or [System.IO.Directory]::Exists($destinationTwo)) {
        throw 'Destination already exists in stage.'
    }

    foreach ($sourcePath in $zipSources) {
        $sourceAttributes = [System.IO.File]::GetAttributes($sourcePath)
        $sourceAttributeBits = [int]$sourceAttributes
        if (($sourceAttributeBits -band ([int][System.IO.FileAttributes]::Directory)) -ne 0) {
            throw ('Source is not a regular file: ' + $sourcePath)
        }
        if (($sourceAttributeBits -band ([int][System.IO.FileAttributes]::ReparsePoint)) -ne 0) {
            throw ('Source must not be a link: ' + $sourcePath)
        }
        $probeStream = [System.IO.File]::Open($sourcePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
        $probeStream.Dispose()
    }

    $copyPairs = @(
        @{ Source = $sourceOne; Destination = $destinationOne },
        @{ Source = $sourceTwo; Destination = $destinationTwo }
    )

    foreach ($copyPair in $copyPairs) {
        $sourcePath = $copyPair.Source
        $destinationPath = $copyPair.Destination
        $sourceStream = $null
        $destinationStream = $null

        $createdDestinations.Add($destinationPath)
        try {
            $sourceStream = [System.IO.File]::Open($sourcePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
            $destinationStream = [System.IO.File]::Open($destinationPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
            $sourceStream.CopyTo($destinationStream)
            $destinationStream.Flush()
        } finally {
            if ($null -ne $destinationStream) {
                $destinationStream.Dispose()
            }
            if ($null -ne $sourceStream) {
                $sourceStream.Dispose()
            }
        }
    }

    $exitCode = 0
} catch {
    foreach ($createdPath in $createdDestinations) {
        try {
            if ([System.IO.File]::Exists($createdPath)) {
                [System.IO.File]::Delete($createdPath)
            }
        } catch {
        }
    }
    [Console]::Error.WriteLine(('Error: ' + $_.Exception.Message))
    $exitCode = 1
}

exit $exitCode
