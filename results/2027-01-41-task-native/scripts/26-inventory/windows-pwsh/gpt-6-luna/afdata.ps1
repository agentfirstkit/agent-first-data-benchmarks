$scriptArguments = $args
$stagedPath = $null
$backupPath = $null

try {
    if ($scriptArguments.Count -ne 1) {
        throw 'Expected exactly one positional ROOT argument.'
    }

    $rootText = [string]$scriptArguments[0]
    if ([string]::IsNullOrWhiteSpace($rootText)) {
        throw 'ROOT must be a non-empty directory path.'
    }

    $rootFullPath = [System.IO.Path]::GetFullPath($rootText)
    if (-not [System.IO.Directory]::Exists($rootFullPath)) {
        throw 'ROOT does not exist or is not a directory.'
    }
    $rootEntry = Get-Item -LiteralPath $rootFullPath -Force -ErrorAction Stop
    if (-not $rootEntry.PSIsContainer -or (($rootEntry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ROOT must be a directory and must not be a symbolic link.'
    }

    $dataPath = [System.IO.Path]::Combine($rootFullPath, 'data')
    if (-not [System.IO.Directory]::Exists($dataPath)) {
        throw 'ROOT/data does not exist or is not a directory.'
    }
    $dataEntry = Get-Item -LiteralPath $dataPath -Force -ErrorAction Stop
    if (-not $dataEntry.PSIsContainer -or (($dataEntry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ROOT/data must be a directory and must not be a symbolic link.'
    }

    $inventoryPath = [System.IO.Path]::Combine($rootFullPath, 'inventory.json')
    if ([System.IO.Directory]::Exists($inventoryPath)) {
        throw 'ROOT/inventory.json must be a regular file path, not a directory.'
    }
    if ([System.IO.File]::Exists($inventoryPath)) {
        $inventoryEntry = Get-Item -LiteralPath $inventoryPath -Force -ErrorAction Stop
        if ($inventoryEntry.PSIsContainer -or (($inventoryEntry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
            throw 'ROOT/inventory.json must not be a symbolic link or special entry.'
        }
    }
    elseif (Test-Path -LiteralPath $inventoryPath) {
        throw 'ROOT/inventory.json is not a regular file path.'
    }

    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $afdataOutput = & afdata file list $dataPath --recursive --relative --suffix '.txt' --to json --raw
    $afdataExitCode = $LASTEXITCODE
    if ($afdataExitCode -ne 0) {
        throw "afdata file list failed with exit code $afdataExitCode."
    }

    $listingText = (@($afdataOutput) -join [Environment]::NewLine).Trim()
    if ($listingText.Length -eq 0 -or $listingText[0] -ne '[') {
        throw 'afdata returned an invalid JSON array.'
    }
    $parsedListing = ConvertFrom-Json -InputObject $listingText -ErrorAction Stop
    $listedPaths = @($parsedListing)

    $ordinalPaths = New-Object 'System.Collections.Generic.List[string]'
    foreach ($listedPath in $listedPaths) {
        if ($listedPath -isnot [string]) {
            throw 'afdata returned a non-string path.'
        }
        if (-not $listedPath.EndsWith('.txt', [System.StringComparison]::Ordinal)) {
            throw 'afdata returned a path without the required case-sensitive suffix.'
        }
        if ([string]::IsNullOrEmpty($listedPath) -or $listedPath.StartsWith('/') -or $listedPath.Contains('\')) {
            throw 'afdata returned a path that is not a normalized relative path.'
        }
        foreach ($pathPart in $listedPath.Split('/')) {
            if ($pathPart.Length -eq 0 -or $pathPart -eq '.' -or $pathPart -eq '..') {
                throw 'afdata returned a path that is not safely relative to data/.'
            }
        }
        [void]$ordinalPaths.Add($listedPath)
    }
    $ordinalPaths.Sort([System.StringComparer]::Ordinal)
    [string[]]$sortedPaths = $ordinalPaths.ToArray()
    $jsonText = ConvertTo-Json -InputObject $sortedPaths -Compress -Depth 2
    $utf8WithoutBom = New-Object System.Text.UTF8Encoding($false)

    $stagedPath = [System.IO.Path]::Combine($rootFullPath, ('.inventory.json.' + [Guid]::NewGuid().ToString('N') + '.tmp'))
    [System.IO.File]::WriteAllText($stagedPath, $jsonText, $utf8WithoutBom)

    if ([System.IO.File]::Exists($inventoryPath)) {
        $backupPath = [System.IO.Path]::Combine($rootFullPath, ('.inventory.json.' + [Guid]::NewGuid().ToString('N') + '.bak'))
        [System.IO.File]::Replace($stagedPath, $inventoryPath, $backupPath)
        [System.IO.File]::Delete($backupPath)
        $backupPath = $null
    }
    else {
        [System.IO.File]::Move($stagedPath, $inventoryPath)
    }
    $stagedPath = $null
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    if ($stagedPath -and [System.IO.File]::Exists($stagedPath)) {
        try { [System.IO.File]::Delete($stagedPath) } catch { }
    }
    if ($backupPath -and [System.IO.File]::Exists($backupPath)) {
        try { [System.IO.File]::Delete($backupPath) } catch { }
    }
    exit 1
}
