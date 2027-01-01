Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Fill-CsvRows {
    param(
        [string]$CsvText,
        $RowList
    )

    if ([string]::IsNullOrEmpty($CsvText)) {
        throw 'CSV input has no header'
    }

    $quoteChar = [char]34
    $commaChar = [char]44
    $lfChar = [char]10
    $crChar = [char]13

    $textLength = $CsvText.Length
    $index = 0
    $fields = New-Object 'System.Collections.Generic.List[string]'
    $builder = New-Object System.Text.StringBuilder

    while ($index -lt $textLength) {
        $fields.Clear()
        $recordDone = $false

        while (-not $recordDone) {
            [void]$builder.Clear()

            if (($index -lt $textLength) -and ($CsvText[$index] -eq $quoteChar)) {
                $index++
                $closed = $false

                while ($index -lt $textLength) {
                    $currentChar = $CsvText[$index]
                    if ($currentChar -eq $quoteChar) {
                        if ((($index + 1) -lt $textLength) -and ($CsvText[$index + 1] -eq $quoteChar)) {
                            [void]$builder.Append($quoteChar)
                            $index += 2
                        } else {
                            $index++
                            $closed = $true
                            break
                        }
                    } else {
                        [void]$builder.Append($currentChar)
                        $index++
                    }
                }

                if (-not $closed) {
                    throw 'Malformed CSV: unterminated quoted field'
                }

                if ($index -ge $textLength) {
                    $fields.Add($builder.ToString())
                    $recordDone = $true
                } else {
                    $afterQuote = $CsvText[$index]
                    if ($afterQuote -eq $commaChar) {
                        $fields.Add($builder.ToString())
                        $index++
                        if ($index -ge $textLength) {
                            $fields.Add('')
                            $recordDone = $true
                        }
                    } elseif ($afterQuote -eq $lfChar) {
                        $fields.Add($builder.ToString())
                        $index++
                        $recordDone = $true
                    } elseif ($afterQuote -eq $crChar) {
                        if ((($index + 1) -lt $textLength) -and ($CsvText[$index + 1] -eq $lfChar)) {
                            $fields.Add($builder.ToString())
                            $index += 2
                            $recordDone = $true
                        } else {
                            throw 'Malformed CSV: bare carriage return'
                        }
                    } else {
                        throw 'Malformed CSV: unexpected character after closing quote'
                    }
                }
            } else {
                $fieldDone = $false

                while (($index -lt $textLength) -and (-not $fieldDone)) {
                    $currentChar = $CsvText[$index]
                    if ($currentChar -eq $commaChar) {
                        $fields.Add($builder.ToString())
                        $index++
                        $fieldDone = $true
                        if ($index -ge $textLength) {
                            $fields.Add('')
                            $recordDone = $true
                        }
                    } elseif ($currentChar -eq $lfChar) {
                        $fields.Add($builder.ToString())
                        $index++
                        $fieldDone = $true
                        $recordDone = $true
                    } elseif ($currentChar -eq $crChar) {
                        if ((($index + 1) -lt $textLength) -and ($CsvText[$index + 1] -eq $lfChar)) {
                            $fields.Add($builder.ToString())
                            $index += 2
                            $fieldDone = $true
                            $recordDone = $true
                        } else {
                            throw 'Malformed CSV: bare carriage return'
                        }
                    } elseif ($currentChar -eq $quoteChar) {
                        throw 'Malformed CSV: quote inside unquoted field'
                    } else {
                        [void]$builder.Append($currentChar)
                        $index++
                    }
                }

                if (-not $fieldDone) {
                    $fields.Add($builder.ToString())
                    $recordDone = $true
                }
            }
        }

        $RowList.Add($fields.ToArray())
    }
}

function ConvertTo-JsonStringLiteral {
    param([string]$TextValue)

    $escapeBuilder = New-Object System.Text.StringBuilder
    [void]$escapeBuilder.Append([char]34)

    for ($charIndex = 0; $charIndex -lt $TextValue.Length; $charIndex++) {
        $charCode = [int]$TextValue[$charIndex]
        if ($charCode -eq 34) {
            [void]$escapeBuilder.Append('\"')
        } elseif ($charCode -eq 92) {
            [void]$escapeBuilder.Append('\\')
        } elseif ($charCode -lt 32) {
            [void]$escapeBuilder.Append('\u')
            [void]$escapeBuilder.Append($charCode.ToString('x4', [System.Globalization.CultureInfo]::InvariantCulture))
        } else {
            [void]$escapeBuilder.Append($TextValue[$charIndex])
        }
    }

    [void]$escapeBuilder.Append([char]34)
    return $escapeBuilder.ToString()
}

$exitCode = 0
$tempPath = $null

try {
    $positionalArgs = @($args)
    if ($positionalArgs.Count -ne 1) {
        throw 'Usage: solution.ps1 ROOT'
    }

    $rootInput = [string]$positionalArgs[0]
    if ($rootInput.Length -eq 0) {
        throw 'ROOT must not be empty'
    }

    $currentLocation = Get-Location
    $currentPath = $currentLocation.ProviderPath
    if ([string]::IsNullOrEmpty($currentPath)) {
        throw 'Current location is not a filesystem path'
    }

    if ([System.IO.Path]::IsPathRooted($rootInput)) {
        $rootFull = [System.IO.Path]::GetFullPath($rootInput)
    } else {
        $combinedRoot = [System.IO.Path]::Combine($currentPath, $rootInput)
        $rootFull = [System.IO.Path]::GetFullPath($combinedRoot)
    }

    if (-not [System.IO.Directory]::Exists($rootFull)) {
        throw 'ROOT does not exist or is not a directory'
    }

    $rootAttributes = [System.IO.File]::GetAttributes($rootFull)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT is not a directory'
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link'
    }

    $csvPath = [System.IO.Path]::Combine($rootFull, 'jobs.csv')
    try {
        $csvAttributes = [System.IO.File]::GetAttributes($csvPath)
    } catch {
        throw 'Missing or inaccessible jobs.csv'
    }

    if (($csvAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'jobs.csv is not a regular file'
    }
    if (($csvAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'jobs.csv must not be a link'
    }

    $reportPath = [System.IO.Path]::Combine($rootFull, 'ready.json')
    $reportExists = $false

    $reportFileExists = [System.IO.File]::Exists($reportPath)
    $reportDirectoryExists = [System.IO.Directory]::Exists($reportPath)
    if ($reportFileExists -or $reportDirectoryExists) {
        if ((-not $reportFileExists) -or $reportDirectoryExists) {
            throw 'ready.json is not a regular file'
        }

        $reportAttributes = [System.IO.File]::GetAttributes($reportPath)
        if (($reportAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
            throw 'ready.json is not a regular file'
        }
        if (($reportAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'ready.json must not be a link'
        }
        $reportExists = $true
    }

    $csvBytes = [System.IO.File]::ReadAllBytes($csvPath)
    $byteOffset = 0
    if (($csvBytes.Length -ge 3) -and ($csvBytes[0] -eq 0xEF) -and ($csvBytes[1] -eq 0xBB) -and ($csvBytes[2] -eq 0xBF)) {
        $byteOffset = 3
    }

    $utf8Strict = New-Object -TypeName 'System.Text.UTF8Encoding' -ArgumentList @($false, $true)
    $csvText = $utf8Strict.GetString($csvBytes, $byteOffset, $csvBytes.Length - $byteOffset)

    $allRows = New-Object 'System.Collections.Generic.List[string[]]'
    Fill-CsvRows -CsvText $csvText -RowList $allRows

    if ($allRows.Count -lt 1) {
        throw 'CSV input has no header row'
    }

    [string[]]$header = $allRows[0]
    $columnCount = $header.Length
    if ($columnCount -lt 3) {
        throw 'CSV header is missing required columns'
    }

    $seenHeaders = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList @([System.StringComparer]::Ordinal)
    $idIndex = -1
    $stateIndex = -1
    $titleIndex = -1

    for ($columnIndex = 0; $columnIndex -lt $columnCount; $columnIndex++) {
        $headerName = $header[$columnIndex]
        if ([string]::IsNullOrEmpty($headerName)) {
            throw 'CSV header contains an empty name'
        }
        if (-not $seenHeaders.Add($headerName)) {
            throw 'CSV header contains a duplicate name'
        }

        if ([string]::Equals($headerName, 'id', [System.StringComparison]::Ordinal)) {
            $idIndex = $columnIndex
        } elseif ([string]::Equals($headerName, 'state', [System.StringComparison]::Ordinal)) {
            $stateIndex = $columnIndex
        } elseif ([string]::Equals($headerName, 'title', [System.StringComparison]::Ordinal)) {
            $titleIndex = $columnIndex
        }
    }

    if (($idIndex -lt 0) -or ($stateIndex -lt 0) -or ($titleIndex -lt 0)) {
        throw 'CSV header is missing id, state, or title'
    }

    for ($rowIndex = 1; $rowIndex -lt $allRows.Count; $rowIndex++) {
        $currentRow = $allRows[$rowIndex]
        if ($currentRow.Length -ne $columnCount) {
            throw 'CSV row width does not match header width'
        }
    }

    $jsonBuilder = New-Object System.Text.StringBuilder
    [void]$jsonBuilder.Append('[')
    $isFirstItem = $true

    for ($rowIndex = 1; $rowIndex -lt $allRows.Count; $rowIndex++) {
        $currentRow = $allRows[$rowIndex]
        $stateValue = $currentRow[$stateIndex]
        if ([string]::Equals($stateValue, 'ready', [System.StringComparison]::Ordinal)) {
            if (-not $isFirstItem) {
                [void]$jsonBuilder.Append(',')
            }
            $isFirstItem = $false

            $idValue = $currentRow[$idIndex]
            $titleValue = $currentRow[$titleIndex]
            [void]$jsonBuilder.Append('{"id":')
            [void]$jsonBuilder.Append((ConvertTo-JsonStringLiteral -TextValue $idValue))
            [void]$jsonBuilder.Append(',"title":')
            [void]$jsonBuilder.Append((ConvertTo-JsonStringLiteral -TextValue $titleValue))
            [void]$jsonBuilder.Append('}')
        }
    }

    [void]$jsonBuilder.Append(']')
    $jsonOutput = $jsonBuilder.ToString()

    $utf8Output = New-Object -TypeName 'System.Text.UTF8Encoding' -ArgumentList @($false, $true)
    $outputBytes = $utf8Output.GetBytes($jsonOutput)

    $tempName = '.ready.json.' + [System.Guid]::NewGuid().ToString('N') + '.tmp'
    $tempPath = [System.IO.Path]::Combine($rootFull, $tempName)

    $tempStream = [System.IO.File]::Open($tempPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $tempStream.Write($outputBytes, 0, $outputBytes.Length)
        $tempStream.Flush($true)
    } finally {
        $tempStream.Dispose()
    }

    if ($reportExists) {
        [System.IO.File]::Replace($tempPath, $reportPath, [NullString]::Value, $true)
    } else {
        [System.IO.File]::Move($tempPath, $reportPath)
    }
    $tempPath = $null
} catch {
    $exitCode = 1
    try {
        [Console]::Error.WriteLine('Error: ' + $_.Exception.Message)
    } catch {
    }
} finally {
    if ($null -ne $tempPath) {
        try {
            if ([System.IO.File]::Exists($tempPath)) {
                [System.IO.File]::Delete($tempPath)
            }
        } catch {
        }
    }
}

exit $exitCode
