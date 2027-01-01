$ErrorActionPreference = 'Stop'

try {
    if ($args.Count -lt 1) {
        throw 'ROOT positional argument is required.'
    }

    $rootText = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootText)) {
        throw 'ROOT must name a directory.'
    }
    $rootPath = [System.IO.Path]::GetFullPath($rootText)
    $rootItem = Get-Item -LiteralPath $rootPath -Force -ErrorAction Stop
    if (-not $rootItem.PSIsContainer -or (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ROOT must be a regular directory.'
    }

    $inputPath = [System.IO.Path]::Combine($rootPath, 'jobs.csv')
    $outputPath = [System.IO.Path]::Combine($rootPath, 'ready.json')

    if (-not [System.IO.File]::Exists($inputPath)) {
        throw 'jobs.csv is missing or is not a regular file.'
    }
    $inputItem = Get-Item -LiteralPath $inputPath -Force -ErrorAction Stop
    if ($inputItem.PSIsContainer -or (($inputItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'jobs.csv must be a regular file.'
    }

    if ([System.IO.Directory]::Exists($outputPath)) {
        throw 'ready.json exists but is not a regular file.'
    }
    if ([System.IO.File]::Exists($outputPath)) {
        $outputItem = Get-Item -LiteralPath $outputPath -Force -ErrorAction Stop
        if ($outputItem.PSIsContainer -or (($outputItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
            throw 'ready.json must be a regular file if it already exists.'
        }
    }

    # Decode strictly as UTF-8; accept and remove an optional UTF-8 BOM.
    $fileBytes = [System.IO.File]::ReadAllBytes($inputPath)
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $csvText = $strictUtf8.GetString($fileBytes)
    if ($csvText.Length -gt 0 -and $csvText[0] -eq [char]0xFEFF) {
        $csvText = $csvText.Substring(1)
    }

    # Validate and count CSV fields with a strict RFC-style quote state machine.
    $records = [System.Collections.Generic.List[object]]::new()
    $currentFields = [System.Collections.Generic.List[string]]::new()
    $fieldBuilder = [System.Text.StringBuilder]::new()
    $csvState = 0 # 0: field start, 1: unquoted, 2: quoted, 3: after closing quote
    $recordOpen = $false
    $textPosition = 0
    while ($textPosition -lt $csvText.Length) {
        $csvChar = $csvText[$textPosition]

        if ($csvState -eq 2) {
            if ($csvChar -eq '"') {
                if (($textPosition + 1) -lt $csvText.Length -and $csvText[$textPosition + 1] -eq '"') {
                    [void]$fieldBuilder.Append('"')
                    $textPosition += 2
                    continue
                }
                $csvState = 3
                $textPosition++
                continue
            }
            if ($csvChar -eq "`r") {
                if (($textPosition + 1) -ge $csvText.Length -or $csvText[$textPosition + 1] -ne "`n") {
                    throw 'Malformed CSV: a carriage return must be followed by a line feed.'
                }
                [void]$fieldBuilder.Append("`r`n")
                $textPosition += 2
                continue
            }
            [void]$fieldBuilder.Append($csvChar)
            $textPosition++
            continue
        }

        if ($csvChar -eq "`r" -or $csvChar -eq "`n") {
            if ($csvChar -eq "`r") {
                if (($textPosition + 1) -ge $csvText.Length -or $csvText[$textPosition + 1] -ne "`n") {
                    throw 'Malformed CSV: a carriage return must be followed by a line feed.'
                }
                $textPosition += 2
            } else {
                $textPosition++
            }
            [void]$currentFields.Add($fieldBuilder.ToString())
            [void]$records.Add($currentFields.ToArray())
            $currentFields = [System.Collections.Generic.List[string]]::new()
            $fieldBuilder.Length = 0
            $csvState = 0
            $recordOpen = $false
            continue
        }

        if ($csvState -eq 0) {
            if ($csvChar -eq ',') {
                [void]$currentFields.Add('')
                $recordOpen = $true
                $textPosition++
                continue
            }
            if ($csvChar -eq '"') {
                $csvState = 2
                $recordOpen = $true
                $textPosition++
                continue
            }
            [void]$fieldBuilder.Append($csvChar)
            $csvState = 1
            $recordOpen = $true
            $textPosition++
            continue
        }

        if ($csvState -eq 1) {
            if ($csvChar -eq ',') {
                [void]$currentFields.Add($fieldBuilder.ToString())
                $fieldBuilder.Length = 0
                $csvState = 0
                $textPosition++
                continue
            }
            if ($csvChar -eq '"') {
                throw 'Malformed CSV: quote inside an unquoted field.'
            }
            [void]$fieldBuilder.Append($csvChar)
            $textPosition++
            continue
        }

        if ($csvState -eq 3) {
            if ($csvChar -eq ',') {
                [void]$currentFields.Add($fieldBuilder.ToString())
                $fieldBuilder.Length = 0
                $csvState = 0
                $textPosition++
                continue
            }
            throw 'Malformed CSV: unexpected character after a closing quote.'
        }
    }

    if ($csvState -eq 2) {
        throw 'Malformed CSV: unterminated quoted field.'
    }
    if ($recordOpen) {
        [void]$currentFields.Add($fieldBuilder.ToString())
        [void]$records.Add($currentFields.ToArray())
    }
    if ($records.Count -eq 0) {
        throw 'CSV must contain a header row.'
    }

    $headerRow = [object[]]$records[0]
    $headerSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $idColumn = -1
    $stateColumn = -1
    $titleColumn = -1
    for ($columnNumber = 0; $columnNumber -lt $headerRow.Length; $columnNumber++) {
        $headerName = [string]$headerRow[$columnNumber]
        if ([string]::IsNullOrEmpty($headerName)) {
            throw 'CSV header names must be nonempty.'
        }
        if (-not $headerSet.Add($headerName)) {
            throw 'CSV header names must be unique.'
        }
        if ($headerName -ceq 'id') { $idColumn = $columnNumber }
        if ($headerName -ceq 'state') { $stateColumn = $columnNumber }
        if ($headerName -ceq 'title') { $titleColumn = $columnNumber }
    }
    if ($idColumn -lt 0 -or $stateColumn -lt 0 -or $titleColumn -lt 0) {
        throw 'CSV header must include id, state, and title.'
    }

    for ($recordNumber = 1; $recordNumber -lt $records.Count; $recordNumber++) {
        $dataRow = [object[]]$records[$recordNumber]
        if ($dataRow.Length -ne $headerRow.Length) {
            throw 'CSV contains a row whose width differs from the header.'
        }
    }

    # afdata performs the supported CSV query and atomically publishes its JSON result.
    $afdataArguments = @(
        'query', $inputPath,
        '--input-format', 'csv',
        '--require-column', 'id', '--require-column', 'state', '--require-column', 'title',
        '--where', '/state', '--equals-text', 'ready',
        '--field', 'id', '--at', '/id',
        '--field', 'title', '--at', '/title',
        '--to', 'json',
        '--output-file', $outputPath,
        '--replace',
        '--under', $rootPath
    )
    & afdata @afdataArguments
    $afdataExitCode = $LASTEXITCODE
    if ($afdataExitCode -ne 0) {
        throw "afdata failed with exit code $afdataExitCode."
    }

    exit 0
}
catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
