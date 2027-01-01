function Stop-WithMessage {
    param([string]$Message)
    [Console]::Error.WriteLine($Message)
    exit 1
}

function Get-CheckedDirectory {
    param([string]$LiteralPath)
    $itemObject = Get-Item -LiteralPath $LiteralPath -Force -ErrorAction Stop
    if (-not ($itemObject -is [System.IO.DirectoryInfo])) {
        throw "Not a directory: $LiteralPath"
    }
    if (($itemObject.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Links are not allowed: $LiteralPath"
    }
    return $itemObject
}

function Assert-NoLinksBelow {
    param([System.IO.DirectoryInfo]$StartDirectory)
    $pendingDirectories = New-Object 'System.Collections.Generic.Stack[System.IO.DirectoryInfo]'
    $pendingDirectories.Push($StartDirectory)
    while ($pendingDirectories.Count -gt 0) {
        $currentDirectory = $pendingDirectories.Pop()
        $childPaths = [System.IO.Directory]::GetFileSystemEntries($currentDirectory.FullName)
        foreach ($childPath in $childPaths) {
            $childItem = Get-Item -LiteralPath $childPath -Force -ErrorAction Stop
            if (($childItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Links are not allowed: $childPath"
            }
            if (($childItem.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
                $pendingDirectories.Push([System.IO.DirectoryInfo]$childItem)
            }
        }
    }
}

try {
    if ($args.Count -ne 1) {
        throw 'Exactly one positional ROOT argument is required.'
    }
    if ([string]::IsNullOrEmpty([string]$args[0])) {
        throw 'ROOT must not be empty.'
    }

    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    $rootDirectory = Get-CheckedDirectory -LiteralPath $rootPath

    # Reject a linked component in ROOT's path as well as a linked ROOT itself.
    $ancestorDirectory = $rootDirectory
    while ($null -ne $ancestorDirectory) {
        if (($ancestorDirectory.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Links are not allowed in ROOT's path: $($ancestorDirectory.FullName)"
        }
        $ancestorDirectory = $ancestorDirectory.Parent
    }

    $buildPath = [System.IO.Path]::Combine($rootDirectory.FullName, 'build')
    $stagePath = [System.IO.Path]::Combine($rootDirectory.FullName, 'stage')
    $buildDirectory = Get-CheckedDirectory -LiteralPath $buildPath
    $stageDirectory = Get-CheckedDirectory -LiteralPath $stagePath
    Assert-NoLinksBelow -StartDirectory $buildDirectory

    # afdata supplies the authoritative list of regular files (including hidden files).
    $listOutput = & afdata file list $buildDirectory.FullName --recursive --relative --suffix .zip --raw
    $afdataExitCode = $LASTEXITCODE
    if ($afdataExitCode -ne 0) {
        throw "afdata file list failed with exit code $afdataExitCode."
    }
    $listJson = [string]::Join("`n", [string[]]@($listOutput))
    $relativePaths = ConvertFrom-Json -InputObject $listJson -ErrorAction Stop
    $relativePathArray = @($relativePaths)
    if ($relativePathArray.Count -ne 2) {
        throw "Expected exactly two regular files with the literal .zip suffix; found $($relativePathArray.Count)."
    }

    $sourceRelatives = New-Object 'System.Collections.Generic.List[string]'
    $sourceNames = New-Object 'System.Collections.Generic.List[string]'
    $basenamesSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($relativeValue in $relativePathArray) {
        if (-not ($relativeValue -is [string])) {
            throw 'afdata returned a non-string path.'
        }
        $relativeName = [string]$relativeValue
        $relativeComponents = $relativeName.Replace('\', '/').Split('/')
        if ([string]::IsNullOrEmpty($relativeName) -or [System.IO.Path]::IsPathRooted($relativeName) -or $relativeName.StartsWith('/') -or $relativeComponents -contains '..' -or $relativeComponents -contains '.') {
            throw "Invalid relative path returned by afdata: $relativeName"
        }
        if (-not $relativeName.EndsWith('.zip', [System.StringComparison]::Ordinal)) {
            throw "File does not have the literal .zip suffix: $relativeName"
        }
        $sourcePath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($buildDirectory.FullName, $relativeName.Replace('/', [System.IO.Path]::DirectorySeparatorChar)))
        if (-not $sourcePath.StartsWith($buildDirectory.FullName.TrimEnd([char[]]@([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)) + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Source path escaped build/: $relativeName"
        }
        $sourceItem = Get-Item -LiteralPath $sourcePath -Force -ErrorAction Stop
        if (-not ($sourceItem -is [System.IO.FileInfo]) -or (($sourceItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
            throw "Input is not a regular non-link file: $relativeName"
        }
        $baseName = [System.IO.Path]::GetFileName($relativeName.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
        if (-not $basenamesSeen.Add($baseName)) {
            throw "Duplicate destination basename: $baseName"
        }
        $sourceRelatives.Add($relativeName)
        $sourceNames.Add($baseName)
    }

    $stageEntries = [System.IO.Directory]::GetFileSystemEntries($stageDirectory.FullName)
    foreach ($sourceName in $sourceNames) {
        foreach ($stageEntry in $stageEntries) {
            if ([string]::Equals([System.IO.Path]::GetFileName($stageEntry), $sourceName, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw "Destination already exists: $stageEntry"
            }
        }
    }

    # afdata stages the complete validated manifest, refusing existing destinations.
    $manifestPath = [System.IO.Path]::Combine($rootDirectory.FullName, '.stage-manifest-' + [guid]::NewGuid().ToString('N') + '.json')
    while ([System.IO.File]::Exists($manifestPath) -or [System.IO.Directory]::Exists($manifestPath)) {
        $manifestPath = [System.IO.Path]::Combine($rootDirectory.FullName, '.stage-manifest-' + [guid]::NewGuid().ToString('N') + '.json')
    }
    $manifestJson = ConvertTo-Json -InputObject ([string[]]$sourceRelatives.ToArray()) -Compress -Depth 5
    try {
        [System.IO.File]::WriteAllText($manifestPath, $manifestJson, (New-Object System.Text.UTF8Encoding($false)))
        $stageOutput = & afdata file stage --destination $stageDirectory.FullName --files $manifestPath --root $buildDirectory.FullName --under $rootDirectory.FullName
        $afdataExitCode = $LASTEXITCODE
        if ($afdataExitCode -ne 0) {
            throw "afdata file stage failed with exit code $afdataExitCode."
        }
        $stageJson = [string]::Join("`n", [string[]]@($stageOutput))
        $stageResult = ConvertFrom-Json -InputObject $stageJson -ErrorAction Stop
        if ($stageResult.kind -ne 'result' -or $stageResult.result.complete -ne $true -or $stageResult.result.file_count -ne 2 -or $stageResult.result.changed_count -ne 2 -or $stageResult.result.failed_count -ne 0) {
            throw 'afdata did not confirm staging exactly two files.'
        }
    }
    finally {
        if ([System.IO.File]::Exists($manifestPath)) {
            [System.IO.File]::Delete($manifestPath)
        }
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine('Invalid input or staging failure.')
    exit 1
}
