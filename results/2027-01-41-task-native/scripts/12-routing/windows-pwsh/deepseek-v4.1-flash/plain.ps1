$ErrorActionPreference = 'Stop'

function Throw-InvalidInput {
    param([string]$MessageText)
    throw (New-Object System.Exception $MessageText)
}

function Skip-JsonWhitespace {
    while ($script:JsonCursor -lt $script:JsonInputLength) {
        $charCode = [int]$script:JsonInputText[$script:JsonCursor]
        if ($charCode -eq 32 -or $charCode -eq 9 -or $charCode -eq 10 -or $charCode -eq 13) {
            $script:JsonCursor = $script:JsonCursor + 1
        }
        else {
            break
        }
    }
}

function Read-JsonStringValue {
    if ($script:JsonCursor -ge $script:JsonInputLength -or [int]$script:JsonInputText[$script:JsonCursor] -ne 34) {
        Throw-InvalidInput 'Invalid JSON string'
    }

    $script:JsonCursor = $script:JsonCursor + 1
    $stringBuilder = New-Object System.Text.StringBuilder

    while ($true) {
        if ($script:JsonCursor -ge $script:JsonInputLength) {
            Throw-InvalidInput 'Unterminated JSON string'
        }

        $currentChar = $script:JsonInputText[$script:JsonCursor]
        $currentCode = [int]$currentChar

        if ($currentCode -eq 34) {
            $script:JsonCursor = $script:JsonCursor + 1
            $script:JsonResult = $stringBuilder.ToString()
            return
        }

        if ($currentCode -lt 32) {
            Throw-InvalidInput 'Unescaped control character in JSON string'
        }

        if ($currentCode -eq 92) {
            $script:JsonCursor = $script:JsonCursor + 1
            if ($script:JsonCursor -ge $script:JsonInputLength) {
                Throw-InvalidInput 'Unterminated JSON escape'
            }

            $escapeCode = [int]$script:JsonInputText[$script:JsonCursor]
            if ($escapeCode -eq 34) {
                [void]$stringBuilder.Append('"')
                $script:JsonCursor = $script:JsonCursor + 1
            }
            elseif ($escapeCode -eq 92) {
                [void]$stringBuilder.Append('\')
                $script:JsonCursor = $script:JsonCursor + 1
            }
            elseif ($escapeCode -eq 47) {
                [void]$stringBuilder.Append('/')
                $script:JsonCursor = $script:JsonCursor + 1
            }
            elseif ($escapeCode -eq 98) {
                [void]$stringBuilder.Append([char]8)
                $script:JsonCursor = $script:JsonCursor + 1
            }
            elseif ($escapeCode -eq 102) {
                [void]$stringBuilder.Append([char]12)
                $script:JsonCursor = $script:JsonCursor + 1
            }
            elseif ($escapeCode -eq 110) {
                [void]$stringBuilder.Append([char]10)
                $script:JsonCursor = $script:JsonCursor + 1
            }
            elseif ($escapeCode -eq 114) {
                [void]$stringBuilder.Append([char]13)
                $script:JsonCursor = $script:JsonCursor + 1
            }
            elseif ($escapeCode -eq 116) {
                [void]$stringBuilder.Append([char]9)
                $script:JsonCursor = $script:JsonCursor + 1
            }
            elseif ($escapeCode -eq 117) {
                if (($script:JsonCursor + 4) -ge $script:JsonInputLength) {
                    Throw-InvalidInput 'Incomplete JSON unicode escape'
                }

                $codeUnit = 0
                $hexOffset = 1
                while ($hexOffset -le 4) {
                    $hexCode = [int]$script:JsonInputText[$script:JsonCursor + $hexOffset]
                    if ($hexCode -ge 48 -and $hexCode -le 57) {
                        $digitValue = $hexCode - 48
                    }
                    elseif ($hexCode -ge 65 -and $hexCode -le 70) {
                        $digitValue = $hexCode - 55
                    }
                    elseif ($hexCode -ge 97 -and $hexCode -le 102) {
                        $digitValue = $hexCode - 87
                    }
                    else {
                        Throw-InvalidInput 'Invalid JSON unicode escape'
                    }
                    $codeUnit = ($codeUnit * 16) + $digitValue
                    $hexOffset = $hexOffset + 1
                }

                [void]$stringBuilder.Append([char]$codeUnit)
                $script:JsonCursor = $script:JsonCursor + 5
            }
            else {
                Throw-InvalidInput 'Invalid JSON escape'
            }
        }
        else {
            [void]$stringBuilder.Append($currentChar)
            $script:JsonCursor = $script:JsonCursor + 1
        }
    }
}

function Read-JsonNumberValue {
    $numberStart = $script:JsonCursor

    if ([int]$script:JsonInputText[$script:JsonCursor] -eq 45) {
        $script:JsonCursor = $script:JsonCursor + 1
    }

    if ($script:JsonCursor -ge $script:JsonInputLength) {
        Throw-InvalidInput 'Invalid JSON number'
    }

    $firstDigitCode = [int]$script:JsonInputText[$script:JsonCursor]
    if ($firstDigitCode -eq 48) {
        $script:JsonCursor = $script:JsonCursor + 1
        if ($script:JsonCursor -lt $script:JsonInputLength) {
            $followingCode = [int]$script:JsonInputText[$script:JsonCursor]
            if ($followingCode -ge 48 -and $followingCode -le 57) {
                Throw-InvalidInput 'Leading zero in JSON number'
            }
        }
    }
    elseif ($firstDigitCode -ge 49 -and $firstDigitCode -le 57) {
        $script:JsonCursor = $script:JsonCursor + 1
        while ($script:JsonCursor -lt $script:JsonInputLength) {
            $digitCode = [int]$script:JsonInputText[$script:JsonCursor]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $script:JsonCursor = $script:JsonCursor + 1
            }
            else {
                break
            }
        }
    }
    else {
        Throw-InvalidInput 'Invalid JSON number'
    }

    if ($script:JsonCursor -lt $script:JsonInputLength -and [int]$script:JsonInputText[$script:JsonCursor] -eq 46) {
        $script:JsonCursor = $script:JsonCursor + 1
        if ($script:JsonCursor -ge $script:JsonInputLength) {
            Throw-InvalidInput 'Incomplete JSON fraction'
        }
        $fractionDigitCode = [int]$script:JsonInputText[$script:JsonCursor]
        if ($fractionDigitCode -lt 48 -or $fractionDigitCode -gt 57) {
            Throw-InvalidInput 'Invalid JSON fraction'
        }
        while ($script:JsonCursor -lt $script:JsonInputLength) {
            $fractionCode = [int]$script:JsonInputText[$script:JsonCursor]
            if ($fractionCode -ge 48 -and $fractionCode -le 57) {
                $script:JsonCursor = $script:JsonCursor + 1
            }
            else {
                break
            }
        }
    }

    if ($script:JsonCursor -lt $script:JsonInputLength) {
        $exponentCode = [int]$script:JsonInputText[$script:JsonCursor]
        if ($exponentCode -eq 101 -or $exponentCode -eq 69) {
            $script:JsonCursor = $script:JsonCursor + 1
            if ($script:JsonCursor -lt $script:JsonInputLength) {
                $signCode = [int]$script:JsonInputText[$script:JsonCursor]
                if ($signCode -eq 43 -or $signCode -eq 45) {
                    $script:JsonCursor = $script:JsonCursor + 1
                }
            }
            if ($script:JsonCursor -ge $script:JsonInputLength) {
                Throw-InvalidInput 'Incomplete JSON exponent'
            }
            $exponentDigitCode = [int]$script:JsonInputText[$script:JsonCursor]
            if ($exponentDigitCode -lt 48 -or $exponentDigitCode -gt 57) {
                Throw-InvalidInput 'Invalid JSON exponent'
            }
            while ($script:JsonCursor -lt $script:JsonInputLength) {
                $exponentDigit = [int]$script:JsonInputText[$script:JsonCursor]
                if ($exponentDigit -ge 48 -and $exponentDigit -le 57) {
                    $script:JsonCursor = $script:JsonCursor + 1
                }
                else {
                    break
                }
            }
        }
    }

    $numberSpelling = $script:JsonInputText.Substring($numberStart, $script:JsonCursor - $numberStart)
    $script:JsonResult = [PSCustomObject]@{ JsonNumberSpelling = $numberSpelling }
}

function Read-JsonLiteralValue {
    param(
        [string]$LiteralText,
        [object]$LiteralValue
    )

    $literalLength = $LiteralText.Length
    if (($script:JsonCursor + $literalLength) -gt $script:JsonInputLength) {
        Throw-InvalidInput 'Invalid JSON literal'
    }
    $literalSegment = $script:JsonInputText.Substring($script:JsonCursor, $literalLength)
    if (-not [string]::Equals($literalSegment, $LiteralText, [System.StringComparison]::Ordinal)) {
        Throw-InvalidInput 'Invalid JSON literal'
    }

    $script:JsonCursor = $script:JsonCursor + $literalLength
    $script:JsonResult = $LiteralValue
}

function Read-JsonObjectValue {
    $script:JsonCursor = $script:JsonCursor + 1
    $objectValue = New-Object -TypeName 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList @([System.StringComparer]::Ordinal)

    Skip-JsonWhitespace
    if ($script:JsonCursor -lt $script:JsonInputLength -and [int]$script:JsonInputText[$script:JsonCursor] -eq 125) {
        $script:JsonCursor = $script:JsonCursor + 1
        $script:JsonResult = $objectValue
        return
    }

    while ($true) {
        Skip-JsonWhitespace
        if ($script:JsonCursor -ge $script:JsonInputLength -or [int]$script:JsonInputText[$script:JsonCursor] -ne 34) {
            Throw-InvalidInput 'Expected JSON object key'
        }

        [void](Read-JsonStringValue)
        $keyText = [string]$script:JsonResult

        Skip-JsonWhitespace
        if ($script:JsonCursor -ge $script:JsonInputLength -or [int]$script:JsonInputText[$script:JsonCursor] -ne 58) {
            Throw-InvalidInput 'Expected colon in JSON object'
        }
        $script:JsonCursor = $script:JsonCursor + 1

        Skip-JsonWhitespace
        [void](Read-JsonValue)
        $memberValue = $script:JsonResult

        if ($objectValue.ContainsKey($keyText)) {
            Throw-InvalidInput 'Duplicate JSON object key'
        }
        [void]$objectValue.Add($keyText, $memberValue)

        Skip-JsonWhitespace
        if ($script:JsonCursor -ge $script:JsonInputLength) {
            Throw-InvalidInput 'Unterminated JSON object'
        }
        $separatorCode = [int]$script:JsonInputText[$script:JsonCursor]
        if ($separatorCode -eq 44) {
            $script:JsonCursor = $script:JsonCursor + 1
            continue
        }
        elseif ($separatorCode -eq 125) {
            $script:JsonCursor = $script:JsonCursor + 1
            break
        }
        else {
            Throw-InvalidInput 'Expected comma or closing brace in JSON object'
        }
    }

    $script:JsonResult = $objectValue
}

function Read-JsonArrayValue {
    $script:JsonCursor = $script:JsonCursor + 1
    $arrayValue = New-Object -TypeName 'System.Collections.Generic.List[object]'

    Skip-JsonWhitespace
    if ($script:JsonCursor -lt $script:JsonInputLength -and [int]$script:JsonInputText[$script:JsonCursor] -eq 93) {
        $script:JsonCursor = $script:JsonCursor + 1
        $script:JsonResult = $arrayValue
        return
    }

    while ($true) {
        Skip-JsonWhitespace
        [void](Read-JsonValue)
        $itemValue = $script:JsonResult
        [void]$arrayValue.Add($itemValue)

        Skip-JsonWhitespace
        if ($script:JsonCursor -ge $script:JsonInputLength) {
            Throw-InvalidInput 'Unterminated JSON array'
        }
        $separatorCode = [int]$script:JsonInputText[$script:JsonCursor]
        if ($separatorCode -eq 44) {
            $script:JsonCursor = $script:JsonCursor + 1
            continue
        }
        elseif ($separatorCode -eq 93) {
            $script:JsonCursor = $script:JsonCursor + 1
            break
        }
        else {
            Throw-InvalidInput 'Expected comma or closing bracket in JSON array'
        }
    }

    $script:JsonResult = $arrayValue
}

function Read-JsonValue {
    Skip-JsonWhitespace
    if ($script:JsonCursor -ge $script:JsonInputLength) {
        Throw-InvalidInput 'Unexpected end of JSON input'
    }

    $valueCode = [int]$script:JsonInputText[$script:JsonCursor]
    if ($valueCode -eq 123) {
        [void](Read-JsonObjectValue)
    }
    elseif ($valueCode -eq 91) {
        [void](Read-JsonArrayValue)
    }
    elseif ($valueCode -eq 34) {
        [void](Read-JsonStringValue)
    }
    elseif ($valueCode -eq 116) {
        [void](Read-JsonLiteralValue -LiteralText 'true' -LiteralValue $true)
    }
    elseif ($valueCode -eq 102) {
        [void](Read-JsonLiteralValue -LiteralText 'false' -LiteralValue $false)
    }
    elseif ($valueCode -eq 110) {
        [void](Read-JsonLiteralValue -LiteralText 'null' -LiteralValue $null)
    }
    elseif ($valueCode -eq 45 -or ($valueCode -ge 48 -and $valueCode -le 57)) {
        [void](Read-JsonNumberValue)
    }
    else {
        Throw-InvalidInput 'Invalid JSON value'
    }
}

function Read-JsonDocument {
    param([string]$InputPath)

    if (-not [System.IO.File]::Exists($InputPath)) {
        Throw-InvalidInput ('Required JSON file is missing: ' + $InputPath)
    }

    $rawBytes = [System.IO.File]::ReadAllBytes($InputPath)
    $startOffset = 0
    if ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 239 -and $rawBytes[1] -eq 187 -and $rawBytes[2] -eq 191) {
        $startOffset = 3
    }

    $strictUtf8 = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList @($false, $true)
    try {
        $decodedText = $strictUtf8.GetString($rawBytes, $startOffset, $rawBytes.Length - $startOffset)
    }
    catch {
        Throw-InvalidInput ('File is not valid UTF-8: ' + $InputPath)
    }

    $script:JsonInputText = $decodedText
    $script:JsonInputLength = $decodedText.Length
    $script:JsonCursor = 0
    $script:JsonResult = $null

    [void](Read-JsonValue)
    Skip-JsonWhitespace
    if ($script:JsonCursor -ne $script:JsonInputLength) {
        Throw-InvalidInput ('Unexpected trailing content in JSON file: ' + $InputPath)
    }

    $documentValue = $script:JsonResult
    if ($null -eq $documentValue -or -not ($documentValue -is [System.Collections.Generic.Dictionary[string,object]])) {
        Throw-InvalidInput ('JSON document root must be an object: ' + $InputPath)
    }

    return $documentValue
}

function Format-JsonStringLiteral {
    param([string]$TextValue)

    $literalBuilder = New-Object System.Text.StringBuilder
    [void]$literalBuilder.Append('"')

    foreach ($charItem in $TextValue.ToCharArray()) {
        $charCode = [int]$charItem
        if ($charCode -eq 34) {
            [void]$literalBuilder.Append('\"')
        }
        elseif ($charCode -eq 92) {
            [void]$literalBuilder.Append('\\')
        }
        elseif ($charCode -eq 8) {
            [void]$literalBuilder.Append('\b')
        }
        elseif ($charCode -eq 12) {
            [void]$literalBuilder.Append('\f')
        }
        elseif ($charCode -eq 10) {
            [void]$literalBuilder.Append('\n')
        }
        elseif ($charCode -eq 13) {
            [void]$literalBuilder.Append('\r')
        }
        elseif ($charCode -eq 9) {
            [void]$literalBuilder.Append('\t')
        }
        elseif ($charCode -lt 32) {
            [void]$literalBuilder.Append('\u')
            [void]$literalBuilder.Append($charCode.ToString('x4', [System.Globalization.CultureInfo]::InvariantCulture))
        }
        else {
            [void]$literalBuilder.Append($charItem)
        }
    }

    [void]$literalBuilder.Append('"')
    return $literalBuilder.ToString()
}

try {
    if ($args.Count -ne 1) {
        Throw-InvalidInput 'Exactly one ROOT argument is required'
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) {
        Throw-InvalidInput 'ROOT argument must not be empty'
    }

    $rootItem = Get-Item -LiteralPath $rootArgument -Force -ErrorAction Stop
    if (-not ($rootItem -is [System.IO.DirectoryInfo])) {
        Throw-InvalidInput 'ROOT must be a directory'
    }
    $rootFullPath = $rootItem.FullName

    $policyPath = [System.IO.Path]::Combine($rootFullPath, 'policy.json')
    $policyDocument = Read-JsonDocument -InputPath $policyPath
    if (-not $policyDocument.ContainsKey('enabled')) {
        Throw-InvalidInput 'policy.json is missing enabled'
    }
    $enabledValue = $policyDocument['enabled']
    if (-not ($enabledValue -is [System.Boolean])) {
        Throw-InvalidInput 'policy.json enabled must be a boolean'
    }

    if ($enabledValue -eq $false) {
        exit 0
    }

    $selectedDirectoryName = $null

    $primaryJsonPath = [System.IO.Path]::Combine($rootFullPath, 'primary.json')
    $primaryDocument = Read-JsonDocument -InputPath $primaryJsonPath
    if (-not $primaryDocument.ContainsKey('healthy')) {
        Throw-InvalidInput 'primary.json is missing healthy'
    }
    $primaryHealthyValue = $primaryDocument['healthy']
    if (-not ($primaryHealthyValue -is [System.Boolean])) {
        Throw-InvalidInput 'primary.json healthy must be a boolean'
    }

    if ($primaryHealthyValue -eq $true) {
        $selectedDirectoryName = 'primary'
    }
    else {
        $backupJsonPath = [System.IO.Path]::Combine($rootFullPath, 'backup.json')
        $backupDocument = Read-JsonDocument -InputPath $backupJsonPath
        if (-not $backupDocument.ContainsKey('healthy')) {
            Throw-InvalidInput 'backup.json is missing healthy'
        }
        $backupHealthyValue = $backupDocument['healthy']
        if (-not ($backupHealthyValue -is [System.Boolean])) {
            Throw-InvalidInput 'backup.json healthy must be a boolean'
        }

        if ($backupHealthyValue -eq $true) {
            $selectedDirectoryName = 'backup'
        }
        else {
            Throw-InvalidInput 'Neither primary nor backup is healthy'
        }
    }

    $selectedDirectoryPath = [System.IO.Path]::Combine($rootFullPath, $selectedDirectoryName)
    $selectedDirectoryItem = Get-Item -LiteralPath $selectedDirectoryPath -Force -ErrorAction Stop
    if (-not ($selectedDirectoryItem -is [System.IO.DirectoryInfo])) {
        Throw-InvalidInput 'Selected source must be a directory'
    }
    $selectedDirectoryFullPath = $selectedDirectoryItem.FullName

    $sourceFilePaths = [System.IO.Directory]::GetFiles($selectedDirectoryFullPath, '*', [System.IO.SearchOption]::TopDirectoryOnly)
    $uniqueLiveNames = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList @([System.StringComparer]::Ordinal)

    foreach ($sourceFilePath in $sourceFilePaths) {
        $sourceFileName = [System.IO.Path]::GetFileName($sourceFilePath)
        if (-not $sourceFileName.EndsWith('.json', [System.StringComparison]::Ordinal)) {
            continue
        }

        $entryDocument = Read-JsonDocument -InputPath $sourceFilePath
        if (-not $entryDocument.ContainsKey('live')) {
            Throw-InvalidInput ('JSON entry is missing live: ' + $sourceFilePath)
        }
        if (-not $entryDocument.ContainsKey('name')) {
            Throw-InvalidInput ('JSON entry is missing name: ' + $sourceFilePath)
        }

        $liveValue = $entryDocument['live']
        if (-not ($liveValue -is [System.Boolean])) {
            Throw-InvalidInput ('JSON entry live must be a boolean: ' + $sourceFilePath)
        }

        $nameValue = $entryDocument['name']
        if (-not ($nameValue -is [System.String])) {
            Throw-InvalidInput ('JSON entry name must be a string: ' + $sourceFilePath)
        }
        if ($nameValue.Length -eq 0) {
            Throw-InvalidInput ('JSON entry name must not be empty: ' + $sourceFilePath)
        }

        if ($liveValue -eq $true) {
            [void]$uniqueLiveNames.Add($nameValue)
        }
    }

    $sortedNameList = New-Object -TypeName 'System.Collections.Generic.List[string]'
    foreach ($liveNameItem in $uniqueLiveNames) {
        [void]$sortedNameList.Add($liveNameItem)
    }
    $sortedNameArray = $sortedNameList.ToArray()
    if ($sortedNameArray.Length -gt 1) {
        [System.Array]::Sort($sortedNameArray, [System.StringComparer]::Ordinal)
    }

    $outputBuilder = New-Object System.Text.StringBuilder
    [void]$outputBuilder.Append('[')
    $firstOutputItem = $true
    foreach ($outputNameItem in $sortedNameArray) {
        if (-not $firstOutputItem) {
            [void]$outputBuilder.Append(',')
        }
        $firstOutputItem = $false
        [void]$outputBuilder.Append((Format-JsonStringLiteral -TextValue $outputNameItem))
    }
    [void]$outputBuilder.Append(']')

    $outputText = $outputBuilder.ToString()
    $outputEncoding = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList @($false, $true)
    $outputBytes = $outputEncoding.GetBytes($outputText)

    $routesPath = [System.IO.Path]::Combine($rootFullPath, 'routes.json')
    [System.IO.File]::WriteAllBytes($routesPath, $outputBytes)

    exit 0
}
catch {
    $failureMessage = $_.Exception.Message
    [Console]::Error.WriteLine(('Error: ' + $failureMessage))
    exit 1
}
