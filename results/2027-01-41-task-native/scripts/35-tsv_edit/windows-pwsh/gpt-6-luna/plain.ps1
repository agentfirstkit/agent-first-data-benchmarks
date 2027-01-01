$ErrorActionPreference = 'Stop'

try {
    $scriptArguments = $args
    if ($scriptArguments.Count -ne 2) {
        throw 'Expected ROOT and ID.'
    }

    $rootPath = [System.IO.Path]::GetFullPath([string]$scriptArguments[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT is not an existing directory.'
    }
    $rootInfo = [System.IO.DirectoryInfo]::new($rootPath)
    if (($rootInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $filePath = [System.IO.Path]::Combine($rootPath, 'jobs.tsv')
    if (-not [System.IO.File]::Exists($filePath)) {
        throw 'jobs.tsv is missing or is not a regular file.'
    }
    $fileInfo = [System.IO.FileInfo]::new($filePath)
    if (($fileInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
        ($fileInfo.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'jobs.tsv must be a regular file.'
    }

    $originalBytes = [System.IO.File]::ReadAllBytes($filePath)
    $utf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $text = $utf8.GetString($originalBytes)
    $textLength = $text.Length

    $records = [System.Collections.Generic.List[object]]::new()
    $position = 0
    if ($text.StartsWith([string][char]0xFEFF, [System.StringComparison]::Ordinal)) { $position = 1 }
    $continueParsing = $true

    while ($continueParsing) {
        $fields = [System.Collections.Generic.List[object]]::new()
        $recordFinished = $false

        while (-not $recordFinished) {
            $fieldStart = $position
            $fieldQuoted = $false
            $fieldValue = ''

            if ($position -lt $textLength -and $text[$position] -eq [char]'"') {
                $fieldQuoted = $true
                $position++
                $builder = [System.Text.StringBuilder]::new()
                $closedQuote = $false
                while ($position -lt $textLength) {
                    $currentCharacter = $text[$position]
                    if ($currentCharacter -eq [char]'"') {
                        if (($position + 1) -lt $textLength -and $text[$position + 1] -eq [char]'"') {
                            [void]$builder.Append([char]'"')
                            $position += 2
                        }
                        else {
                            $position++
                            $closedQuote = $true
                            break
                        }
                    }
                    elseif ($currentCharacter -eq [char]"`r") {
                        if (($position + 1) -ge $textLength -or $text[$position + 1] -ne [char]"`n") {
                            throw 'Malformed input: lone carriage return.'
                        }
                        [void]$builder.Append("`r`n")
                        $position += 2
                    }
                    else {
                        [void]$builder.Append($currentCharacter)
                        $position++
                    }
                }
                if (-not $closedQuote) {
                    throw 'Malformed input: unterminated quoted field.'
                }
                $fieldValue = $builder.ToString()
                if ($position -lt $textLength -and
                    $text[$position] -ne [char]"`t" -and
                    $text[$position] -ne [char]"`n" -and
                    $text[$position] -ne [char]"`r") {
                    throw 'Malformed input: characters after a closing quote.'
                }
            }
            else {
                $plainStart = $position
                while ($position -lt $textLength -and
                    $text[$position] -ne [char]"`t" -and
                    $text[$position] -ne [char]"`n" -and
                    $text[$position] -ne [char]"`r") {
                    if ($text[$position] -eq [char]'"') {
                        throw 'Malformed input: quote in an unquoted field.'
                    }
                    $position++
                }
                $fieldValue = $text.Substring($plainStart, $position - $plainStart)
            }

            $fieldLength = $position - $fieldStart
            [void]$fields.Add([pscustomobject]@{
                Value = $fieldValue
                Start = $fieldStart
                Length = $fieldLength
                Quoted = $fieldQuoted
            })

            if ($position -ge $textLength) {
                $recordFinished = $true
                $continueParsing = $false
            }
            elseif ($text[$position] -eq [char]"`t") {
                $position++
            }
            elseif ($text[$position] -eq [char]"`n") {
                $position++
                $recordFinished = $true
                if ($position -ge $textLength) { $continueParsing = $false }
            }
            elseif ($text[$position] -eq [char]"`r") {
                if (($position + 1) -ge $textLength -or $text[$position + 1] -ne [char]"`n") {
                    throw 'Malformed input: lone carriage return.'
                }
                $position += 2
                $recordFinished = $true
                if ($position -ge $textLength) { $continueParsing = $false }
            }
            else {
                throw 'Malformed input.'
            }
        }

        [void]$records.Add([pscustomobject]@{ Fields = $fields })
    }

    if ($records.Count -eq 0) {
        throw 'Input has no header record.'
    }

    $headerFields = $records[0].Fields
    $headerNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $idColumn = -1
    $stateColumn = -1
    for ($column = 0; $column -lt $headerFields.Count; $column++) {
        $headerName = [string]$headerFields[$column].Value
        if ($headerName.Length -eq 0) {
            throw 'Header names must be nonempty.'
        }
        if (-not $headerNames.Add($headerName)) {
            throw 'Header names must be unique.'
        }
        if ([System.StringComparer]::Ordinal.Equals($headerName, 'id')) { $idColumn = $column }
        if ([System.StringComparer]::Ordinal.Equals($headerName, 'state')) { $stateColumn = $column }
    }
    if ($idColumn -lt 0 -or $stateColumn -lt 0) {
        throw 'Header must contain id and state.'
    }

    $requestedId = [string]$scriptArguments[1]
    $matchCount = 0
    $matchedField = $null
    for ($recordIndex = 1; $recordIndex -lt $records.Count; $recordIndex++) {
        $rowFields = $records[$recordIndex].Fields
        if ($rowFields.Count -ne $headerFields.Count) {
            throw 'Malformed input: row width does not match the header.'
        }
        if ([System.StringComparer]::Ordinal.Equals([string]$rowFields[$idColumn].Value, $requestedId)) {
            $matchCount++
            if ($matchCount -eq 1) { $matchedField = $rowFields[$stateColumn] }
        }
    }

    if ($matchCount -ne 1) {
        if ($matchCount -eq 0) { throw 'No record has the requested id.' }
        throw 'More than one record has the requested id.'
    }

    if (-not [System.StringComparer]::Ordinal.Equals([string]$matchedField.Value, 'done')) {
        if ($matchedField.Quoted) { $replacement = '"done"' }
        else { $replacement = 'done' }
        $updatedText = $text.Substring(0, [int]$matchedField.Start) + $replacement +
            $text.Substring([int]$matchedField.Start + [int]$matchedField.Length)
        $updatedBytes = $utf8.GetBytes($updatedText)
        [System.IO.File]::WriteAllBytes($filePath, $updatedBytes)
    }

    exit 0
}
catch {
    [System.Console]::Error.WriteLine([string]$_.Exception.Message)
    exit 1
}
