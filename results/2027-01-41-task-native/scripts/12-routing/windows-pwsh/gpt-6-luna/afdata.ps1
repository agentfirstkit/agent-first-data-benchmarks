$ErrorActionPreference = 'Stop'

function Read-AfdataField {
    param(
        [string]$FilePath,
        [string]$JsonPointer,
        [string]$ExpectedType,
        [string]$Description
    )

    $eventLines = @(& afdata read $FilePath $JsonPointer --require-type $ExpectedType)
    $afExitCode = $LASTEXITCODE
    if ($afExitCode -ne 0) {
        throw "Invalid or missing $Description in '$FilePath'."
    }
    if ($eventLines.Count -ne 1) {
        throw "Could not read $Description in '$FilePath'."
    }

    try {
        $parsedEvent = ConvertFrom-Json -InputObject ([string]$eventLines[0]) -ErrorAction Stop
    }
    catch {
        throw "Could not parse afdata output for $Description in '$FilePath'."
    }

    if ($null -eq $parsedEvent -or $null -eq $parsedEvent.result) {
        throw "Could not read $Description in '$FilePath'."
    }
    return $parsedEvent
}

try {
    if ($args.Count -lt 1 -or [string]::IsNullOrEmpty([string]$args[0])) {
        throw 'ROOT directory argument is required.'
    }

    $rootDirectory = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootDirectory)) {
        throw "ROOT directory does not exist: '$rootDirectory'."
    }

    $policyPath = [System.IO.Path]::Combine($rootDirectory, 'policy.json')
    if (-not [System.IO.File]::Exists($policyPath)) {
        throw "Required file is missing: '$policyPath'."
    }
    $policyEvent = Read-AfdataField $policyPath '/enabled' 'boolean' 'enabled boolean'
    $enabledValue = $policyEvent.result.value
    if ($enabledValue -isnot [bool]) {
        throw "Invalid enabled boolean in '$policyPath'."
    }
    if (-not $enabledValue) {
        exit 0
    }

    $selectedSource = $null
    $primaryStatusPath = [System.IO.Path]::Combine($rootDirectory, 'primary.json')
    if (-not [System.IO.File]::Exists($primaryStatusPath)) {
        throw "Required file is missing: '$primaryStatusPath'."
    }
    $primaryEvent = Read-AfdataField $primaryStatusPath '/healthy' 'boolean' 'healthy boolean'
    $primaryHealthy = $primaryEvent.result.value
    if ($primaryHealthy -isnot [bool]) {
        throw "Invalid healthy boolean in '$primaryStatusPath'."
    }

    if ($primaryHealthy) {
        $selectedSource = 'primary'
    }
    else {
        $backupStatusPath = [System.IO.Path]::Combine($rootDirectory, 'backup.json')
        if (-not [System.IO.File]::Exists($backupStatusPath)) {
            throw "Required file is missing: '$backupStatusPath'."
        }
        $backupEvent = Read-AfdataField $backupStatusPath '/healthy' 'boolean' 'healthy boolean'
        $backupHealthy = $backupEvent.result.value
        if ($backupHealthy -isnot [bool]) {
            throw "Invalid healthy boolean in '$backupStatusPath'."
        }
        if (-not $backupHealthy) {
            throw 'Neither primary nor backup is healthy.'
        }
        $selectedSource = 'backup'
    }

    $selectedDirectory = [System.IO.Path]::Combine($rootDirectory, $selectedSource)
    if (-not [System.IO.Directory]::Exists($selectedDirectory)) {
        throw "Required directory is missing: '$selectedDirectory'."
    }

    $liveNames = [System.Collections.Generic.List[string]]::new()
    $uniqueNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $sourceFiles = [System.IO.Directory]::GetFiles($selectedDirectory, '*', [System.IO.SearchOption]::TopDirectoryOnly)
    foreach ($sourceFile in $sourceFiles) {
        if (-not [string]::Equals([System.IO.Path]::GetExtension($sourceFile), '.json', [System.StringComparison]::Ordinal)) {
            continue
        }

        $liveEvent = Read-AfdataField $sourceFile '/live' 'boolean' 'live boolean'
        $isLive = $liveEvent.result.value
        if ($isLive -isnot [bool]) {
            throw "Invalid live boolean in '$sourceFile'."
        }

        $nameEvent = Read-AfdataField $sourceFile '/name' 'string' 'name string'
        $fileNameValue = $nameEvent.result.value
        if ($fileNameValue -isnot [string] -or $fileNameValue.Length -eq 0) {
            throw "Name must be a nonempty string in '$sourceFile'."
        }

        if ($isLive -and $uniqueNames.Add($fileNameValue)) {
            $liveNames.Add($fileNameValue)
        }
    }

    $sortedNames = $liveNames.ToArray()
    [System.Array]::Sort($sortedNames, [System.StringComparer]::Ordinal)
    $jsonOutput = ConvertTo-Json -InputObject $sortedNames -Compress -Depth 100
    $routesPath = [System.IO.Path]::Combine($rootDirectory, 'routes.json')
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($routesPath, $jsonOutput, $utf8NoBom)
}
catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}

exit 0
