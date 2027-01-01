$ErrorActionPreference = 'Stop'

function Read-StrictCsv {
    param([string]$Text)

    $allRecords = New-Object 'System.Collections.Generic.List[object]'
    $currentRow = New-Object 'System.Collections.Generic.List[string]'
    $currentField = New-Object System.Text.StringBuilder
    $csvState = 0
    $rowHasInput = $false
    $position = 0

    while ($position -lt $Text.Length) {
        $currentChar = $Text[$position]
        $isLineFeed = ($currentChar -eq "`n")
        $isCarriageReturn = ($currentChar -eq "`r")
        if ($isCarriageReturn) {
            if (($position + 1) -ge $Text.Length -or $Text[$position + 1] -ne "`n") {
                throw 'CSV contains a bare carriage return.'
            }
        }
        $isRecordEnd = $isLineFeed -or $isCarriageReturn

        if ($csvState -eq 0) {
            if ($currentChar -eq ',') {
                [void]$currentRow.Add($currentField.ToString())
                [void]$currentField.Clear()
                $rowHasInput = $true
            }
            elseif ($currentChar -eq '"') {
                $csvState = 2
                $rowHasInput = $true
            }
            elseif ($isRecordEnd) {
                [void]$currentRow.Add($currentField.ToString())
                [void]$allRecords.Add([object]$currentRow.ToArray())
                $currentRow.Clear()
                [void]$currentField.Clear()
                $rowHasInput = $false
            }
            else {
                [void]$currentField.Append($currentChar)
                $csvState = 1
                $rowHasInput = $true
            }
        }
        elseif ($csvState -eq 1) {
            if ($currentChar -eq ',') {
                [void]$currentRow.Add($currentField.ToString())
                [void]$currentField.Clear()
                $csvState = 0
            }
            elseif ($currentChar -eq '"') {
                throw 'CSV contains a quote inside an unquoted field.'
            }
            elseif ($isRecordEnd) {
                [void]$currentRow.Add($currentField.ToString())
                [void]$allRecords.Add([object]$currentRow.ToArray())
                $currentRow.Clear()
                [void]$currentField.Clear()
                $csvState = 0
                $rowHasInput = $false
            }
            else {
                [void]$currentField.Append($currentChar)
            }
        }
        elseif ($csvState -eq 2) {
            if ($currentChar -eq '"') {
                $csvState = 3
            }
            elseif ($isCarriageReturn) {
                [void]$currentField.Append("`r`n")
            }
            else {
                [void]$currentField.Append($currentChar)
            }
        }
        else {
            if ($currentChar -eq '"') {
                [void]$currentField.Append('"')
                $csvState = 2
            }
            elseif ($currentChar -eq ',') {
                [void]$currentRow.Add($currentField.ToString())
                [void]$currentField.Clear()
                $csvState = 0
            }
            elseif ($isRecordEnd) {
                [void]$currentRow.Add($currentField.ToString())
                [void]$allRecords.Add([object]$currentRow.ToArray())
                $currentRow.Clear()
                [void]$currentField.Clear()
                $csvState = 0
                $rowHasInput = $false
            }
            else {
                throw 'CSV contains characters after a closing quote.'
            }
        }

        if ($isRecordEnd) {
            if ($isCarriageReturn) { $position++ }
        }
        $position++
    }

    if ($csvState -eq 2) {
        throw 'CSV contains an unterminated quoted field.'
    }
    if ($rowHasInput) {
        [void]$currentRow.Add($currentField.ToString())
        [void]$allRecords.Add([object]$currentRow.ToArray())
    }

    return ,([object[]]$allRecords.ToArray())
}

try {
    if ($args.Count -lt 1) {
        throw 'A ROOT directory argument is required.'
    }

    $rootInput = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootInput)) {
        throw 'ROOT must be a nonempty directory path.'
    }
    $rootPath = [System.IO.Path]::GetFullPath($rootInput)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT directory does not exist.'
    }

    $csvPath = [System.IO.Path]::Combine($rootPath, 'jobs.csv')
    $reportPath = [System.IO.Path]::Combine($rootPath, 'ready.json')
    if (-not [System.IO.File]::Exists($csvPath)) {
        throw 'jobs.csv is missing or is not a regular file.'
    }
    if ([System.IO.Directory]::Exists($reportPath)) {
        throw 'ready.json exists as a directory.'
    }

    $inputBytes = [System.IO.File]::ReadAllBytes($csvPath)
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $csvText = $strictUtf8.GetString($inputBytes)
    if ($csvText.Length -gt 0 -and $csvText[0] -eq [char]0xFEFF) {
        $csvText = $csvText.Substring(1)
    }

    $csvRecords = Read-StrictCsv -Text $csvText
    if ($csvRecords.Count -lt 1) {
        throw 'CSV header is missing.'
    }

    $header = [string[]]$csvRecords[0]
    $seenHeaders = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    for ($headerIndex = 0; $headerIndex -lt $header.Length; $headerIndex++) {
        if ([string]::IsNullOrEmpty($header[$headerIndex])) {
            throw 'CSV header names must be nonempty.'
        }
        if (-not $seenHeaders.Add($header[$headerIndex])) {
            throw 'CSV header names must be unique.'
        }
    }

    $idIndex = -1
    $stateIndex = -1
    $titleIndex = -1
    for ($headerIndex = 0; $headerIndex -lt $header.Length; $headerIndex++) {
        if ([string]::Equals($header[$headerIndex], 'id', [System.StringComparison]::Ordinal)) { $idIndex = $headerIndex }
        if ([string]::Equals($header[$headerIndex], 'state', [System.StringComparison]::Ordinal)) { $stateIndex = $headerIndex }
        if ([string]::Equals($header[$headerIndex], 'title', [System.StringComparison]::Ordinal)) { $titleIndex = $headerIndex }
    }
    if ($idIndex -lt 0 -or $stateIndex -lt 0 -or $titleIndex -lt 0) {
        throw 'CSV header must include id, state, and title.'
    }

    $readyItems = New-Object 'System.Collections.Generic.List[object]'
    for ($recordIndex = 1; $recordIndex -lt $csvRecords.Count; $recordIndex++) {
        $dataRow = [string[]]$csvRecords[$recordIndex]
        if ($dataRow.Length -ne $header.Length) {
            throw 'CSV row width does not match the header.'
        }
        if ([string]::Equals($dataRow[$stateIndex], 'ready', [System.StringComparison]::Ordinal)) {
            $readyItem = [pscustomobject][ordered]@{
                id = [string]$dataRow[$idIndex]
                title = [string]$dataRow[$titleIndex]
            }
            [void]$readyItems.Add($readyItem)
        }
    }

    $jsonText = ConvertTo-Json -InputObject ([object[]]$readyItems.ToArray()) -Compress -Depth 3
    $jsonBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($jsonText + "`n")

    $temporaryPath = $null
    $backupPath = $null
    try {
        do {
            $temporaryPath = [System.IO.Path]::Combine($rootPath, '.ready.json.' + [guid]::NewGuid().ToString('N') + '.tmp')
            try {
                $outputStream = [System.IO.File]::Open($temporaryPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
                break
            }
            catch [System.IO.IOException] {
                $outputStream = $null
            }
        } while ($true)

        try {
            $outputStream.Write($jsonBytes, 0, $jsonBytes.Length)
            $outputStream.Flush($true)
        }
        finally {
            $outputStream.Dispose()
        }

        if ([System.IO.File]::Exists($reportPath)) {
            $backupPath = [System.IO.Path]::Combine($rootPath, '.ready.json.' + [guid]::NewGuid().ToString('N') + '.bak')
            [System.IO.File]::Replace($temporaryPath, $reportPath, $backupPath)
            $temporaryPath = $null
            [System.IO.File]::Delete($backupPath)
            $backupPath = $null
        }
        else {
            [System.IO.File]::Move($temporaryPath, $reportPath)
            $temporaryPath = $null
        }
    }
    finally {
        if ($null -ne $temporaryPath -and [System.IO.File]::Exists($temporaryPath)) {
            [System.IO.File]::Delete($temporaryPath)
        }
        if ($null -ne $backupPath -and [System.IO.File]::Exists($backupPath)) {
            [System.IO.File]::Delete($backupPath)
        }
    }

    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
