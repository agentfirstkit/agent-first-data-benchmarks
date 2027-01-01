Set-StrictMode -Version 2.0

function Stop-WithError {
    param([string]$MessageText)
    [Console]::Error.WriteLine($MessageText)
    exit 1
}

function Get-FieldValue {
    param([string]$SourceText, $FieldInfo)
    $rawStart = [int]$FieldInfo.RawStart
    $rawEnd = [int]$FieldInfo.RawEnd
    if (-not $FieldInfo.Quoted) {
        return $SourceText.Substring($rawStart, $rawEnd - $rawStart)
    }

    $innerStart = $rawStart + 1
    $innerEnd = $rawEnd - 1
    if ($innerEnd -le $innerStart) {
        return ''
    }

    $firstQuote = $SourceText.IndexOf([char]34, $innerStart, $innerEnd - $innerStart)
    if ($firstQuote -lt 0) {
        return $SourceText.Substring($innerStart, $innerEnd - $innerStart)
    }

    $builder = New-Object System.Text.StringBuilder
    $idx = $innerStart
    while ($idx -lt $innerEnd) {
        if ([int]$SourceText[$idx] -eq 34) {
            [void]$builder.Append([char]34)
            $idx += 2
        } else {
            [void]$builder.Append($SourceText[$idx])
            $idx++
        }
    }
    return $builder.ToString()
}

try {
    if ($args.Count -ne 2) {
        Stop-WithError 'Usage: solution.ps1 ROOT ID'
    }

    $rootArg = [string]$args[0]
    $idArg = [string]$args[1]
    if ([string]::IsNullOrEmpty($rootArg)) {
        Stop-WithError 'Invalid root path.'
    }

    try {
        $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    } catch {
        Stop-WithError 'Invalid root path.'
    }

    if (-not [System.IO.Directory]::Exists($rootFull)) {
        Stop-WithError 'Root directory not found.'
    }
    try {
        $rootAttrs = [System.IO.File]::GetAttributes($rootFull)
    } catch {
        Stop-WithError 'Cannot inspect root directory.'
    }
    if (($rootAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Stop-WithError 'Root must not be a link.'
    }

    $jobsPath = [System.IO.Path]::Combine($rootFull, 'jobs.tsv')
    if (-not [System.IO.File]::Exists($jobsPath)) {
        Stop-WithError 'jobs.tsv not found.'
    }
    try {
        $fileAttrs = [System.IO.File]::GetAttributes($jobsPath)
    } catch {
        Stop-WithError 'Cannot inspect jobs.tsv.'
    }
    if (($fileAttrs -band [System.IO.FileAttributes]::Directory) -ne 0) {
        Stop-WithError 'jobs.tsv must be a regular file.'
    }
    if (($fileAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Stop-WithError 'jobs.tsv must not be a link.'
    }

    try {
        $rawBytes = [System.IO.File]::ReadAllBytes($jobsPath)
    } catch {
        Stop-WithError 'Cannot read jobs.tsv.'
    }

    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    try {
        $text = $utf8Strict.GetString($rawBytes)
    } catch {
        Stop-WithError 'jobs.tsv is not valid UTF-8.'
    }

    $textLen = $text.Length
    $pos = 0
    if ($textLen -gt 0 -and [int]$text[0] -eq 65279) {
        $pos = 1
    }

    $records = New-Object 'System.Collections.Generic.List[object]'

    while ($pos -lt $textLen) {
        $fields = New-Object 'System.Collections.Generic.List[object]'
        $recordFinished = $false

        while (-not $recordFinished) {
            $fieldStart = $pos
            $quoted = $false

            if ($pos -lt $textLen -and [int]$text[$pos] -eq 34) {
                $quoted = $true
                $pos++
                $closed = $false
                while ($pos -lt $textLen) {
                    $ch = [int]$text[$pos]
                    if ($ch -eq 34) {
                        if (($pos + 1) -lt $textLen -and [int]$text[$pos + 1] -eq 34) {
                            $pos += 2
                        } else {
                            $pos++
                            $closed = $true
                            break
                        }
                    } else {
                        $pos++
                    }
                }
                if (-not $closed) {
                    Stop-WithError 'Malformed quoted field.'
                }

                $fieldEnd = $pos
                $fieldObj = [pscustomobject]@{
                    RawStart = $fieldStart
                    RawEnd = $fieldEnd
                    Quoted = $quoted
                }
                [void]$fields.Add($fieldObj)

                if ($pos -ge $textLen) {
                    $recordFinished = $true
                } else {
                    $nextCh = [int]$text[$pos]
                    if ($nextCh -eq 9) {
                        $pos++
                    } elseif ($nextCh -eq 10) {
                        $pos++
                        $recordFinished = $true
                    } elseif ($nextCh -eq 13) {
                        if ((($pos + 1) -lt $textLen) -and ([int]$text[$pos + 1] -eq 10)) {
                            $pos += 2
                            $recordFinished = $true
                        } else {
                            Stop-WithError 'Malformed line ending.'
                        }
                    } else {
                        Stop-WithError 'Malformed quoted field trailing characters.'
                    }
                }
            } else {
                while ($pos -lt $textLen) {
                    $ch = [int]$text[$pos]
                    if ($ch -eq 9 -or $ch -eq 10) {
                        break
                    }
                    if ($ch -eq 13) {
                        if ((($pos + 1) -lt $textLen) -and ([int]$text[$pos + 1] -eq 10)) {
                            break
                        } else {
                            Stop-WithError 'Bare carriage return.'
                        }
                    }
                    if ($ch -eq 34) {
                        Stop-WithError 'Quote in unquoted field.'
                    }
                    $pos++
                }

                $fieldEnd = $pos
                $fieldObj = [pscustomobject]@{
                    RawStart = $fieldStart
                    RawEnd = $fieldEnd
                    Quoted = $quoted
                }
                [void]$fields.Add($fieldObj)

                if ($pos -ge $textLen) {
                    $recordFinished = $true
                } else {
                    $nextCh = [int]$text[$pos]
                    if ($nextCh -eq 9) {
                        $pos++
                    } elseif ($nextCh -eq 10) {
                        $pos++
                        $recordFinished = $true
                    } elseif ($nextCh -eq 13) {
                        $pos += 2
                        $recordFinished = $true
                    }
                }
            }
        }

        [void]$records.Add($fields)
    }

    if ($records.Count -lt 1) {
        Stop-WithError 'Missing header.'
    }

    $headerFields = $records[0]
    $headerCount = $headerFields.Count
    $headerNames = New-Object 'System.Collections.Generic.List[string]'
    $idIndex = -1
    $stateIndex = -1

    for ($colIdx = 0; $colIdx -lt $headerCount; $colIdx++) {
        $headerField = $headerFields[$colIdx]
        $nameValue = Get-FieldValue $text $headerField
        if ($nameValue.Length -eq 0) {
            Stop-WithError 'Empty header field.'
        }
        for ($prevIdx = 0; $prevIdx -lt $headerNames.Count; $prevIdx++) {
            if ([string]::Equals($headerNames[$prevIdx], $nameValue, [System.StringComparison]::Ordinal)) {
                Stop-WithError 'Duplicate header field.'
            }
        }
        [void]$headerNames.Add($nameValue)

        if ([string]::Equals($nameValue, 'id', [System.StringComparison]::Ordinal)) {
            if ($idIndex -ne -1) {
                Stop-WithError 'Duplicate id header.'
            }
            $idIndex = $colIdx
        } elseif ([string]::Equals($nameValue, 'state', [System.StringComparison]::Ordinal)) {
            if ($stateIndex -ne -1) {
                Stop-WithError 'Duplicate state header.'
            }
            $stateIndex = $colIdx
        }
    }

    if ($idIndex -lt 0 -or $stateIndex -lt 0) {
        Stop-WithError 'Missing id or state header.'
    }

    $matchCount = 0
    $matchedField = $null
    $matchedAlreadyDone = $false

    for ($rowIdx = 1; $rowIdx -lt $records.Count; $rowIdx++) {
        $rowFields = $records[$rowIdx]
        if ($rowFields.Count -ne $headerCount) {
            Stop-WithError 'Wrong row width.'
        }

        $idField = $rowFields[$idIndex]
        $rowIdValue = Get-FieldValue $text $idField
        if ([string]::Equals($rowIdValue, $idArg, [System.StringComparison]::Ordinal)) {
            $matchCount++
            if ($matchCount -gt 1) {
                Stop-WithError 'Multiple matching records.'
            }
            $matchedField = $rowFields[$stateIndex]
            $stateValue = Get-FieldValue $text $matchedField
            if ([string]::Equals($stateValue, 'done', [System.StringComparison]::Ordinal)) {
                $matchedAlreadyDone = $true
            } else {
                $matchedAlreadyDone = $false
            }
        }
    }

    if ($matchCount -ne 1) {
        Stop-WithError 'Missing matching record.'
    }

    if ($matchedAlreadyDone) {
        exit 0
    }

    if ($matchedField.Quoted) {
        $replacementText = '"done"'
    } else {
        $replacementText = 'done'
    }

    $outputText = $text.Substring(0, $matchedField.RawStart) + $replacementText + $text.Substring($matchedField.RawEnd)
    $outputBytes = $utf8Strict.GetBytes($outputText)

    try {
        [System.IO.File]::WriteAllBytes($jobsPath, $outputBytes)
    } catch {
        Stop-WithError 'Cannot write jobs.tsv.'
    }

    exit 0
} catch {
    [Console]::Error.WriteLine('Invalid input.')
    exit 1
}
