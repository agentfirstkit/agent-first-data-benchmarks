$ErrorActionPreference = 'Stop'

$tempPath = $null
$backupPath = $null
try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one positional argument: ROOT.'
    }

    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must be an existing directory.'
    }

    $srcPath = [System.IO.Path]::Combine($rootPath, 'src')
    if (-not [System.IO.Directory]::Exists($srcPath)) {
        throw 'ROOT must contain a src directory.'
    }

    $destinationPath = [System.IO.Path]::Combine($rootPath, 'names.json')
    if ([System.IO.Directory]::Exists($destinationPath)) {
        throw 'names.json exists but is not a regular file.'
    }

    $utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)
    $pyprojectFiles = @(Get-ChildItem -LiteralPath $srcPath -Force -Recurse -File | Where-Object { $_.Name -ceq 'pyproject.toml' })
    $nameList = [System.Collections.Generic.List[string]]::new()

    foreach ($projectFile in $pyprojectFiles) {
        # Decode strictly first so malformed byte sequences are rejected before parsing.
        $fileBytes = [System.IO.File]::ReadAllBytes($projectFile.FullName)
        $null = $utf8Strict.GetString($fileBytes)

        $afOutput = & afdata read $projectFile.FullName '/project/name' --require-type string --max-input-bytes 2147483647
        $afExitCode = $LASTEXITCODE
        if ($afExitCode -ne 0) {
            throw "Invalid TOML project file: $($projectFile.FullName)"
        }

        $eventText = [string]::Join("`n", [string[]]$afOutput)
        if ([string]::IsNullOrWhiteSpace($eventText)) {
            throw "afdata returned no project name for: $($projectFile.FullName)"
        }
        $eventObject = ConvertFrom-Json -InputObject $eventText -ErrorAction Stop
        if ($eventObject.kind -cne 'result' -or $null -eq $eventObject.result -or $eventObject.result.value -isnot [string]) {
            throw "Invalid project.name in: $($projectFile.FullName)"
        }

        $projectName = [string]$eventObject.result.value
        if ($projectName.Length -eq 0) {
            throw "project.name must be a nonempty string in: $($projectFile.FullName)"
        }
        $nameList.Add($projectName)
    }

    $nameList.Sort([System.StringComparer]::Ordinal)
    $nameArray = $nameList.ToArray()
    $jsonText = ConvertTo-Json -InputObject $nameArray -Compress -Depth 2
    $outputBytes = $utf8Strict.GetBytes($jsonText)

    $tempName = '.names.json.' + [System.Guid]::NewGuid().ToString('N') + '.tmp'
    $tempPath = [System.IO.Path]::Combine($rootPath, $tempName)
    $fileStream = [System.IO.File]::Open($tempPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $fileStream.Write($outputBytes, 0, $outputBytes.Length)
        $fileStream.Flush($true)
    }
    finally {
        $fileStream.Dispose()
    }

    if ([System.IO.File]::Exists($destinationPath)) {
        $backupName = '.names.json.' + [System.Guid]::NewGuid().ToString('N') + '.bak'
        $backupPath = [System.IO.Path]::Combine($rootPath, $backupName)
        [System.IO.File]::Replace($tempPath, $destinationPath, $backupPath)
        $tempPath = $null
        [System.IO.File]::Delete($backupPath)
        $backupPath = $null
    }
    else {
        [System.IO.File]::Move($tempPath, $destinationPath)
        $tempPath = $null
    }
    exit 0
}
catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
finally {
    if ($null -ne $tempPath) {
        try {
            [System.IO.File]::Delete($tempPath)
        }
        catch {
            # Best effort cleanup of the uniquely named staging file.
        }
    }
    if ($null -ne $backupPath) {
        try {
            [System.IO.File]::Delete($backupPath)
        }
        catch {
            # Best effort cleanup of the uniquely named replacement backup.
        }
    }
}
