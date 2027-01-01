$exitCode = 0
try {
    if ($args.Count -lt 1) {
        throw 'A ROOT directory argument is required.'
    }

    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must be an existing directory.'
    }

    $inputPath = [System.IO.Path]::Combine($rootPath, 'in')
    if (-not [System.IO.Directory]::Exists($inputPath)) {
        throw 'The input directory ROOT\in is missing.'
    }

    $reportList = New-Object 'System.Collections.Generic.List[System.IO.FileInfo]'
    $directoryInfo = New-Object System.IO.DirectoryInfo($inputPath)
    foreach ($candidateFile in $directoryInfo.GetFiles()) {
        if ($candidateFile.Name.EndsWith('.json', [System.StringComparison]::OrdinalIgnoreCase)) {
            $reportList.Add($candidateFile)
        }
    }

    $matchedIds = New-Object 'System.Collections.Generic.List[string]'
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)

    foreach ($reportFile in $reportList) {
        $reportBytes = [System.IO.File]::ReadAllBytes($reportFile.FullName)
        $byteOffset = 0
        if ($reportBytes.Length -ge 3 -and $reportBytes[0] -eq 0xEF -and $reportBytes[1] -eq 0xBB -and $reportBytes[2] -eq 0xBF) {
            $byteOffset = 3
        }
        $jsonText = $strictUtf8.GetString($reportBytes, $byteOffset, $reportBytes.Length - $byteOffset)
        $reportObject = ConvertFrom-Json -InputObject $jsonText -ErrorAction Stop

        if ($null -eq $reportObject -or $reportObject -isnot [System.Management.Automation.PSCustomObject]) {
            throw ("Invalid report object in '{0}'." -f $reportFile.Name)
        }

        $idProperty = $null
        $okProperty = $null
        foreach ($reportProperty in $reportObject.PSObject.Properties) {
            if ([string]::Equals($reportProperty.Name, 'id', [System.StringComparison]::Ordinal)) {
                $idProperty = $reportProperty
            }
            elseif ([string]::Equals($reportProperty.Name, 'ok', [System.StringComparison]::Ordinal)) {
                $okProperty = $reportProperty
            }
        }

        if ($null -eq $idProperty -or $idProperty.Value -isnot [string] -or $idProperty.Value.Length -eq 0) {
            throw ("Invalid or missing id in '{0}'." -f $reportFile.Name)
        }
        if ($null -eq $okProperty -or $okProperty.Value -isnot [bool]) {
            throw ("Invalid or missing ok in '{0}'." -f $reportFile.Name)
        }
        if ($okProperty.Value) {
            $matchedIds.Add([string]$idProperty.Value)
        }
    }

    $matchedIds.Sort([System.StringComparer]::Ordinal)
    $outputIds = $matchedIds.ToArray()
    $outputJson = ConvertTo-Json -InputObject $outputIds -Compress -ErrorAction Stop
    $outputPath = [System.IO.Path]::Combine($rootPath, 'result.json')

    if ([System.IO.File]::Exists($outputPath) -or [System.IO.Directory]::Exists($outputPath)) {
        $outputAttributes = [System.IO.File]::GetAttributes($outputPath)
        if (($outputAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or ($outputAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
            throw 'ROOT\result.json must be a regular file if it already exists.'
        }
    }

    $outputEncoding = New-Object System.Text.UTF8Encoding($false)
    $outputBytes = $outputEncoding.GetBytes($outputJson)
    $temporaryPath = $null
    $backupPath = $null
    try {
        do {
            $candidatePath = [System.IO.Path]::Combine($rootPath, ('.result.json.' + [System.Guid]::NewGuid().ToString('N') + '.tmp'))
        } while ([System.IO.File]::Exists($candidatePath) -or [System.IO.Directory]::Exists($candidatePath))

        $outputStream = [System.IO.File]::Open($candidatePath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $temporaryPath = $candidatePath
        try {
            $outputStream.Write($outputBytes, 0, $outputBytes.Length)
            $outputStream.Flush($true)
        }
        finally {
            $outputStream.Dispose()
        }

        if ([System.IO.File]::Exists($outputPath)) {
            do {
                $backupPath = [System.IO.Path]::Combine($rootPath, ('.result.json.' + [System.Guid]::NewGuid().ToString('N') + '.bak'))
            } while ([System.IO.File]::Exists($backupPath) -or [System.IO.Directory]::Exists($backupPath))
            [System.IO.File]::Replace($temporaryPath, $outputPath, $backupPath)
            [System.IO.File]::Delete($backupPath)
            $backupPath = $null
        }
        else {
            [System.IO.File]::Move($temporaryPath, $outputPath)
        }
        $temporaryPath = $null
    }
    finally {
        if ($null -ne $temporaryPath -and [System.IO.File]::Exists($temporaryPath)) {
            [System.IO.File]::Delete($temporaryPath)
        }
        if ($null -ne $backupPath -and [System.IO.File]::Exists($backupPath)) {
            [System.IO.File]::Delete($backupPath)
        }
    }
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    $exitCode = 1
}
exit $exitCode
