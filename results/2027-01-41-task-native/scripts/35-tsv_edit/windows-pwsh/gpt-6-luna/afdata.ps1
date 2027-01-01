if ($args.Count -ne 2) {
    [Console]::Error.WriteLine('Usage: solution.ps1 ROOT ID')
    exit 1
}

$rootArg = [string]$args[0]
$jobId = [string]$args[1]
$tempPath = $null
$backupPath = $null
$tempCreated = $false
$backupCreated = $false

try {
    $rootPath = [IO.Path]::GetFullPath($rootArg)
    $rootAttributes = [IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [IO.FileAttributes]::Directory) -eq 0 -or
        ($rootAttributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Invalid root directory.'
    }

    $jobsPath = [IO.Path]::GetFullPath([IO.Path]::Combine($rootPath, 'jobs.tsv'))
    $jobsAttributes = [IO.File]::GetAttributes($jobsPath)
    if (($jobsAttributes -band [IO.FileAttributes]::Directory) -ne 0 -or
        ($jobsAttributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Invalid jobs.tsv file.'
    }

    [byte[]]$sourceBytes = [IO.File]::ReadAllBytes($jobsPath)
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $null = $strictUtf8.GetString($sourceBytes)

    $bomLength = 0
    if ($sourceBytes.Length -ge 3 -and $sourceBytes[0] -eq 239 -and
        $sourceBytes[1] -eq 187 -and $sourceBytes[2] -eq 191) {
        $bomLength = 3
    }
    if ($sourceBytes.Length -eq $bomLength) {
        throw 'Empty input.'
    }

    $allRows = New-Object System.Collections.ArrayList
    $cursor = $bomLength
    while ($cursor -lt $sourceBytes.Length) {
        $fieldList = New-Object System.Collections.ArrayList
        $recordFinished = $false
        while (-not $recordFinished) {
            $fieldStart = $cursor
            $contentStart = $cursor
            $contentEnd = $cursor
            $fieldEnd = $cursor
            $wasQuoted = $false
            $fieldValue = ''

            if ($cursor -lt $sourceBytes.Length -and $sourceBytes[$cursor] -eq 34) {
                $wasQuoted = $true
                $contentStart = $cursor + 1
                $scan = $contentStart
                $foundClosingQuote = $false
                while ($scan -lt $sourceBytes.Length) {
                    $currentByte = $sourceBytes[$scan]
                    if ($currentByte -eq 34) {
                        if ($scan + 1 -lt $sourceBytes.Length -and $sourceBytes[$scan + 1] -eq 34) {
                            $scan += 2
                        }
                        else {
                            $contentEnd = $scan
                            $cursor = $scan + 1
                            $fieldEnd = $cursor
                            $foundClosingQuote = $true
                            break
                        }
                    }
                    elseif ($currentByte -eq 13) {
                        if ($scan + 1 -ge $sourceBytes.Length -or $sourceBytes[$scan + 1] -ne 10) {
                            throw 'Malformed CR line ending.'
                        }
                        $scan += 2
                    }
                    else {
                        $scan++
                    }
                }
                if (-not $foundClosingQuote) {
                    throw 'Unclosed quoted field.'
                }
                $fieldValue = $strictUtf8.GetString($sourceBytes, $contentStart, $contentEnd - $contentStart).Replace('""', '"')
            }
            else {
                $scan = $cursor
                while ($scan -lt $sourceBytes.Length -and $sourceBytes[$scan] -ne 9 -and
                    $sourceBytes[$scan] -ne 10 -and $sourceBytes[$scan] -ne 13) {
                    if ($sourceBytes[$scan] -eq 34) {
                        throw 'Quote in unquoted field.'
                    }
                    $scan++
                }
                $contentEnd = $scan
                $fieldEnd = $scan
                $cursor = $scan
                $fieldValue = $strictUtf8.GetString($sourceBytes, $contentStart, $contentEnd - $contentStart)
            }

            $field = [pscustomobject]@{
                Value = $fieldValue
                Start = $fieldStart
                End = $fieldEnd
                ContentStart = $contentStart
                ContentEnd = $contentEnd
                Quoted = $wasQuoted
            }
            $null = $fieldList.Add($field)

            if ($cursor -eq $sourceBytes.Length) {
                $recordFinished = $true
            }
            elseif ($sourceBytes[$cursor] -eq 9) {
                $cursor++
            }
            elseif ($sourceBytes[$cursor] -eq 10) {
                $cursor++
                $recordFinished = $true
            }
            elseif ($sourceBytes[$cursor] -eq 13) {
                if ($cursor + 1 -ge $sourceBytes.Length -or $sourceBytes[$cursor + 1] -ne 10) {
                    throw 'Malformed CR line ending.'
                }
                $cursor += 2
                $recordFinished = $true
            }
            else {
                throw 'Malformed field separator.'
            }
        }

        $row = [pscustomobject]@{ Cells = [object[]]$fieldList.ToArray() }
        $null = $allRows.Add($row)
    }

    if ($allRows.Count -eq 0) {
        throw 'Missing header.'
    }
    $headerCells = $allRows[0].Cells
    $columnCount = $headerCells.Length
    if ($columnCount -eq 0) {
        throw 'Missing header.'
    }

    $idColumn = -1
    $stateColumn = -1
    for ($headerIndex = 0; $headerIndex -lt $columnCount; $headerIndex++) {
        $headerName = [string]$headerCells[$headerIndex].Value
        if ($headerName.Length -eq 0) {
            throw 'Empty header name.'
        }
        for ($priorIndex = 0; $priorIndex -lt $headerIndex; $priorIndex++) {
            if ([string]::Equals($headerName, [string]$headerCells[$priorIndex].Value, [StringComparison]::Ordinal)) {
                throw 'Duplicate header name.'
            }
        }
        if ([string]::Equals($headerName, 'id', [StringComparison]::Ordinal)) {
            $idColumn = $headerIndex
        }
        if ([string]::Equals($headerName, 'state', [StringComparison]::Ordinal)) {
            $stateColumn = $headerIndex
        }
    }
    if ($idColumn -lt 0 -or $stateColumn -lt 0) {
        throw 'Required header missing.'
    }

    $matchingRows = New-Object System.Collections.ArrayList
    for ($rowIndex = 1; $rowIndex -lt $allRows.Count; $rowIndex++) {
        $dataRow = $allRows[$rowIndex]
        if ($dataRow.Cells.Length -ne $columnCount) {
            throw 'Wrong row width.'
        }
        if ([string]::Equals([string]$dataRow.Cells[$idColumn].Value, $jobId, [StringComparison]::Ordinal)) {
            $null = $matchingRows.Add($dataRow)
        }
    }

    $afdataOutput = & afdata query $jobsPath --input-format tsv --require-column id --require-column state --select /id --raw
    $afdataExitCode = $LASTEXITCODE
    if ($afdataExitCode -ne 0) {
        throw 'afdata rejected the TSV input.'
    }
    $afdataJson = [string]::Join("`n", [string[]]@($afdataOutput))
    $afdataRows = ConvertFrom-Json -InputObject $afdataJson -ErrorAction Stop
    $afdataRecordCount = @($afdataRows).Count

    if ($afdataRecordCount -ne ($allRows.Count - 1)) {
        throw 'TSV parser results disagree.'
    }
    if ($matchingRows.Count -ne 1) {
        throw 'ID must match exactly one record.'
    }

    $stateCell = $matchingRows[0].Cells[$stateColumn]
    if ([string]::Equals([string]$stateCell.Value, 'done', [StringComparison]::Ordinal)) {
        exit 0
    }

    $newFieldBytes = [Text.Encoding]::ASCII.GetBytes('done')
    if ($stateCell.Quoted) {
        $replaceStart = [int]$stateCell.ContentStart
        $replaceEnd = [int]$stateCell.ContentEnd
    }
    else {
        $replaceStart = [int]$stateCell.Start
        $replaceEnd = [int]$stateCell.End
    }

    $newLength = $sourceBytes.Length - ($replaceEnd - $replaceStart) + $newFieldBytes.Length
    [byte[]]$updatedBytes = New-Object byte[] $newLength
    if ($replaceStart -gt 0) {
        [Array]::Copy($sourceBytes, 0, $updatedBytes, 0, $replaceStart)
    }
    [Array]::Copy($newFieldBytes, 0, $updatedBytes, $replaceStart, $newFieldBytes.Length)
    $suffixStart = $replaceEnd
    $suffixLength = $sourceBytes.Length - $suffixStart
    if ($suffixLength -gt 0) {
        [Array]::Copy($sourceBytes, $suffixStart, $updatedBytes, $replaceStart + $newFieldBytes.Length, $suffixLength)
    }

    $tempName = '.jobs.tsv.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    $tempPath = [IO.Path]::Combine($rootPath, $tempName)
    $tempStream = New-Object IO.FileStream($tempPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    $tempCreated = $true
    try {
        $tempStream.Write($updatedBytes, 0, $updatedBytes.Length)
        $tempStream.Flush($true)
    }
    finally {
        $tempStream.Dispose()
    }
    $backupName = '.jobs.tsv.' + [Guid]::NewGuid().ToString('N') + '.bak'
    $backupPath = [IO.Path]::Combine($rootPath, $backupName)
    [IO.File]::Replace($tempPath, $jobsPath, $backupPath)
    $backupCreated = $true
    $tempCreated = $false
    $tempPath = $null
    [IO.File]::Delete($backupPath)
    $backupCreated = $false
    $backupPath = $null
    exit 0
}
catch {
    if ($tempCreated -and $null -ne $tempPath) {
        try {
            if ([IO.File]::Exists($tempPath)) {
                [IO.File]::Delete($tempPath)
            }
        }
        catch {
        }
    }
    if ($backupCreated -and $null -ne $backupPath) {
        try {
            if ([IO.File]::Exists($backupPath)) {
                [IO.File]::Delete($backupPath)
            }
        }
        catch {
        }
    }
    [Console]::Error.WriteLine('Invalid input or operation failed.')
    exit 1
}
