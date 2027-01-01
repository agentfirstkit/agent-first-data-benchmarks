$ErrorActionPreference = 'Stop'
$tempPath = $null
$backupPath = $null
try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one positional ROOT argument.'
    }

    $rootArg = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArg)) {
        throw 'ROOT must not be empty.'
    }
    $resolvedRoot = Resolve-Path -LiteralPath $rootArg -ErrorAction Stop
    $rootPath = [System.IO.Path]::GetFullPath($resolvedRoot.ProviderPath)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT is not a directory.'
    }

    $notesPath = [System.IO.Path]::Combine($rootPath, 'notes')
    if (-not [System.IO.Directory]::Exists($notesPath)) {
        throw 'ROOT/notes is absent or is not a directory.'
    }

    $indexPath = [System.IO.Path]::Combine($rootPath, 'index.json')
    if ([System.IO.Directory]::Exists($indexPath)) {
        throw 'index.json is a directory.'
    }

    $listingOutput = & afdata file list $notesPath --relative --suffix .md --raw
    $listingExitCode = $LASTEXITCODE
    if ($listingExitCode -ne 0) {
        throw "afdata file list failed with exit code $listingExitCode."
    }
    $listingText = [string]$listingOutput
    if ([string]::IsNullOrWhiteSpace($listingText)) {
        throw 'afdata returned an empty listing.'
    }
    $trimmedListing = $listingText.Trim()
    if ($trimmedListing.Length -lt 2 -or $trimmedListing[0] -ne '[' -or $trimmedListing[$trimmedListing.Length - 1] -ne ']') {
        throw 'afdata returned an invalid JSON array.'
    }
    $parsedListing = ConvertFrom-Json -InputObject $listingText -ErrorAction Stop
    if ($trimmedListing -match '^\[\s*\]$') {
        $listedNames = @()
    } elseif ($parsedListing -is [System.Array]) {
        $listedNames = $parsedListing
    } else {
        $listedNames = @($parsedListing)
    }

    $orderedNames = New-Object 'System.Collections.Generic.List[string]'
    $nameBySortKey = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::Ordinal)
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    foreach ($listedName in $listedNames) {
        if ($listedName -isnot [string]) {
            throw 'afdata returned a non-string filename.'
        }
        if ($listedName.Length -eq 0 -or $listedName.Contains('/') -or $listedName.Contains('\') -or -not $listedName.EndsWith('.md', [System.StringComparison]::Ordinal)) {
            throw 'afdata returned a name outside the requested direct .md files.'
        }
        $nameBytes = $strictUtf8.GetBytes($listedName)
        $sortKey = [System.BitConverter]::ToString($nameBytes).Replace('-', '')
        if ($nameBySortKey.ContainsKey($sortKey)) {
            throw 'afdata returned a duplicate filename.'
        }
        $nameBySortKey.Add($sortKey, $listedName)
    }
    $sortKeys = New-Object 'System.Collections.Generic.List[string]'
    foreach ($sortKey in $nameBySortKey.Keys) {
        [void]$sortKeys.Add($sortKey)
    }
    $sortKeys.Sort([System.StringComparer]::Ordinal)
    foreach ($sortKey in $sortKeys) {
        [void]$orderedNames.Add($nameBySortKey[$sortKey])
    }

    $jsonText = ConvertTo-Json -InputObject ([string[]]$orderedNames.ToArray()) -Compress -ErrorAction Stop
    $jsonBytes = $strictUtf8.GetBytes($jsonText)

    $tempName = '.index.json.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    $tempPath = [System.IO.Path]::Combine($rootPath, $tempName)
    $fileStream = New-Object System.IO.FileStream($tempPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $fileStream.Write($jsonBytes, 0, $jsonBytes.Length)
        $fileStream.Flush($true)
    } finally {
        $fileStream.Dispose()
    }

    if ([System.IO.File]::Exists($indexPath)) {
        $backupName = '.index.json.' + [Guid]::NewGuid().ToString('N') + '.bak'
        $backupPath = [System.IO.Path]::Combine($rootPath, $backupName)
        [System.IO.File]::Replace($tempPath, $indexPath, $backupPath)
        $tempPath = $null
        [System.IO.File]::Delete($backupPath)
        $backupPath = $null
    } else {
        [System.IO.File]::Move($tempPath, $indexPath)
        $tempPath = $null
    }
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
} finally {
    if ($null -ne $tempPath -and [System.IO.File]::Exists($tempPath)) {
        try { [System.IO.File]::Delete($tempPath) } catch { }
    }
    if ($null -ne $backupPath -and [System.IO.File]::Exists($backupPath)) {
        try { [System.IO.File]::Delete($backupPath) } catch { }
    }
}
