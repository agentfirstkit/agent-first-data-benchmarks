$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Skip-JsonWhitespace {
    param([hashtable]$State)

    $textValue = [string]$State['Text']
    $textLength = [int]$State['Length']
    $indexValue = [int]$State['Index']

    while ($indexValue -lt $textLength) {
        $charCode = [int]$textValue[$indexValue]
        if ($charCode -eq 32 -or $charCode -eq 9 -or $charCode -eq 10 -or $charCode -eq 13) {
            $indexValue += 1
        }
        else {
            break
        }
    }

    $State['Index'] = $indexValue
}

function Read-JsonStringToken {
    param([hashtable]$State)

    $textValue = [string]$State['Text']
    $textLength = [int]$State['Length']
    $indexValue = [int]$State['Index']

    if ($indexValue -ge $textLength -or [int]$textValue[$indexValue] -ne 34) {
        throw 'Expected a JSON string'
    }

    $startIndex = $indexValue
    $indexValue += 1
    $builder = New-Object System.Text.StringBuilder

    while ($indexValue -lt $textLength) {
        $currentChar = $textValue[$indexValue]
        $codePoint = [int]$currentChar

        if ($codePoint -eq 34) {
            $indexValue += 1
            $State['Index'] = $indexValue
            return @{
                Value = $builder.ToString()
                Start = $startIndex
                End = $indexValue
            }
        }

        if ($codePoint -eq 92) {
            $indexValue += 1
            if ($indexValue -ge $textLength) {
                throw 'Incomplete JSON escape sequence'
            }

            $escapeChar = $textValue[$indexValue]
            $escapeCode = [int]$escapeChar

            if ($escapeCode -eq 34) {
                [void]$builder.Append([char]34)
                $indexValue += 1
            }
            elseif ($escapeCode -eq 92) {
                [void]$builder.Append([char]92)
                $indexValue += 1
            }
            elseif ($escapeCode -eq 47) {
                [void]$builder.Append([char]47)
                $indexValue += 1
            }
            elseif ($escapeCode -eq 98) {
                [void]$builder.Append([char]8)
                $indexValue += 1
            }
            elseif ($escapeCode -eq 102) {
                [void]$builder.Append([char]12)
                $indexValue += 1
            }
            elseif ($escapeCode -eq 110) {
                [void]$builder.Append([char]10)
                $indexValue += 1
            }
            elseif ($escapeCode -eq 114) {
                [void]$builder.Append([char]13)
                $indexValue += 1
            }
            elseif ($escapeCode -eq 116) {
                [void]$builder.Append([char]9)
                $indexValue += 1
            }
            elseif ($escapeCode -eq 117) {
                if ($indexValue + 4 -ge $textLength) {
                    throw 'Incomplete JSON unicode escape sequence'
                }

                $unicodeValue = 0
                $digitOffset = 1
                while ($digitOffset -le 4) {
                    $hexCode = [int]$textValue[$indexValue + $digitOffset]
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
                        throw 'Invalid JSON unicode escape sequence'
                    }

                    $unicodeValue = ($unicodeValue * 16) + $digitValue
                    $digitOffset += 1
                }

                [void]$builder.Append([char]$unicodeValue)
                $indexValue += 5
            }
            else {
                throw 'Invalid JSON escape sequence'
            }
        }
        else {
            if ($codePoint -lt 32) {
                throw 'Unescaped control character in JSON string'
            }

            [void]$builder.Append($currentChar)
            $indexValue += 1
        }
    }

    throw 'Unterminated JSON string'
}

function Read-JsonNumberToken {
    param([hashtable]$State)

    $textValue = [string]$State['Text']
    $textLength = [int]$State['Length']
    $indexValue = [int]$State['Index']
    $startIndex = $indexValue

    if ([int]$textValue[$indexValue] -eq 45) {
        $indexValue += 1
        if ($indexValue -ge $textLength) {
            throw 'Invalid JSON number'
        }
    }

    $firstDigit = [int]$textValue[$indexValue]
    if ($firstDigit -eq 48) {
        $indexValue += 1
    }
    elseif ($firstDigit -ge 49 -and $firstDigit -le 57) {
        $indexValue += 1
        while ($indexValue -lt $textLength) {
            $digitCode = [int]$textValue[$indexValue]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $indexValue += 1
            }
            else {
                break
            }
        }
    }
    else {
        throw 'Invalid JSON number'
    }

    if ($indexValue -lt $textLength -and [int]$textValue[$indexValue] -eq 46) {
        $indexValue += 1
        if ($indexValue -ge $textLength) {
            throw 'Invalid JSON number fraction'
        }

        $fractionCode = [int]$textValue[$indexValue]
        if ($fractionCode -lt 48 -or $fractionCode -gt 57) {
            throw 'Invalid JSON number fraction'
        }

        while ($indexValue -lt $textLength) {
            $fractionCode = [int]$textValue[$indexValue]
            if ($fractionCode -ge 48 -and $fractionCode -le 57) {
                $indexValue += 1
            }
            else {
                break
            }
        }
    }

    if ($indexValue -lt $textLength) {
        $exponentCode = [int]$textValue[$indexValue]
        if ($exponentCode -eq 101 -or $exponentCode -eq 69) {
            $indexValue += 1
            if ($indexValue -ge $textLength) {
                throw 'Invalid JSON number exponent'
            }

            $signCode = [int]$textValue[$indexValue]
            if ($signCode -eq 43 -or $signCode -eq 45) {
                $indexValue += 1
                if ($indexValue -ge $textLength) {
                    throw 'Invalid JSON number exponent'
                }
            }

            $exponentDigit = [int]$textValue[$indexValue]
            if ($exponentDigit -lt 48 -or $exponentDigit -gt 57) {
                throw 'Invalid JSON number exponent'
            }

            while ($indexValue -lt $textLength) {
                $exponentDigit = [int]$textValue[$indexValue]
                if ($exponentDigit -ge 48 -and $exponentDigit -le 57) {
                    $indexValue += 1
                }
                else {
                    break
                }
            }
        }
    }

    $State['Index'] = $indexValue
    return @{
        Kind = 'number'
        Start = $startIndex
        End = $indexValue
    }
}

function Read-JsonLiteralToken {
    param(
        [hashtable]$State,
        [string]$Literal,
        [string]$Kind,
        [object]$LiteralValue
    )

    $textValue = [string]$State['Text']
    $textLength = [int]$State['Length']
    $indexValue = [int]$State['Index']
    $literalLength = $Literal.Length

    if ($indexValue + $literalLength -gt $textLength) {
        throw 'Invalid JSON literal'
    }

    $segment = $textValue.Substring($indexValue, $literalLength)
    if (-not [string]::Equals($segment, $Literal, [System.StringComparison]::Ordinal)) {
        throw 'Invalid JSON literal'
    }

    $State['Index'] = $indexValue + $literalLength
    return @{
        Kind = $Kind
        Value = $LiteralValue
        Start = $indexValue
        End = $indexValue + $literalLength
    }
}

function Add-OrdinalKey {
    param(
        [System.Collections.ArrayList]$KeyList,
        [string]$KeyName
    )

    foreach ($existingKey in $KeyList) {
        if ([string]::Equals([string]$existingKey, $KeyName, [System.StringComparison]::Ordinal)) {
            throw 'Duplicate JSON object key'
        }
    }

    [void]$KeyList.Add($KeyName)
}

function Parse-JsonArrayValue {
    param([hashtable]$State)

    $textValue = [string]$State['Text']
    $textLength = [int]$State['Length']
    $indexValue = [int]$State['Index']
    $startIndex = $indexValue

    if ($indexValue -ge $textLength -or [int]$textValue[$indexValue] -ne 91) {
        throw 'Expected a JSON array'
    }

    $indexValue += 1
    $State['Index'] = $indexValue
    Skip-JsonWhitespace $State
    $indexValue = [int]$State['Index']

    if ($indexValue -lt $textLength -and [int]$textValue[$indexValue] -eq 93) {
        $indexValue += 1
        $State['Index'] = $indexValue
        return @{
            Kind = 'array'
            Start = $startIndex
            End = $indexValue
        }
    }

    while ($true) {
        [void](Parse-JsonValue $State)
        Skip-JsonWhitespace $State
        $indexValue = [int]$State['Index']

        if ($indexValue -ge $textLength) {
            throw 'Unterminated JSON array'
        }

        $separatorCode = [int]$textValue[$indexValue]
        if ($separatorCode -eq 44) {
            $indexValue += 1
            $State['Index'] = $indexValue
            continue
        }

        if ($separatorCode -eq 93) {
            $indexValue += 1
            $State['Index'] = $indexValue
            return @{
                Kind = 'array'
                Start = $startIndex
                End = $indexValue
            }
        }

        throw 'Invalid JSON array separator'
    }
}

function Parse-JsonObjectValue {
    param([hashtable]$State)

    $textValue = [string]$State['Text']
    $textLength = [int]$State['Length']
    $indexValue = [int]$State['Index']
    $startIndex = $indexValue

    if ($indexValue -ge $textLength -or [int]$textValue[$indexValue] -ne 123) {
        throw 'Expected a JSON object'
    }

    $indexValue += 1
    $State['Index'] = $indexValue
    Skip-JsonWhitespace $State
    $indexValue = [int]$State['Index']

    if ($indexValue -lt $textLength -and [int]$textValue[$indexValue] -eq 125) {
        $indexValue += 1
        $State['Index'] = $indexValue
        return @{
            Kind = 'object'
            Start = $startIndex
            End = $indexValue
        }
    }

    $seenKeys = New-Object System.Collections.ArrayList

    while ($true) {
        Skip-JsonWhitespace $State
        $indexValue = [int]$State['Index']

        if ($indexValue -ge $textLength -or [int]$textValue[$indexValue] -ne 34) {
            throw 'Expected a JSON object key'
        }

        $keyToken = Read-JsonStringToken $State
        Add-OrdinalKey $seenKeys ([string]$keyToken['Value'])

        Skip-JsonWhitespace $State
        $indexValue = [int]$State['Index']
        if ($indexValue -ge $textLength -or [int]$textValue[$indexValue] -ne 58) {
            throw 'Expected a JSON object colon'
        }

        $indexValue += 1
        $State['Index'] = $indexValue
        [void](Parse-JsonValue $State)

        Skip-JsonWhitespace $State
        $indexValue = [int]$State['Index']
        if ($indexValue -ge $textLength) {
            throw 'Unterminated JSON object'
        }

        $separatorCode = [int]$textValue[$indexValue]
        if ($separatorCode -eq 44) {
            $indexValue += 1
            $State['Index'] = $indexValue
            continue
        }

        if ($separatorCode -eq 125) {
            $indexValue += 1
            $State['Index'] = $indexValue
            return @{
                Kind = 'object'
                Start = $startIndex
                End = $indexValue
            }
        }

        throw 'Invalid JSON object separator'
    }
}

function Parse-JsonValue {
    param([hashtable]$State)

    Skip-JsonWhitespace $State
    $textValue = [string]$State['Text']
    $textLength = [int]$State['Length']
    $indexValue = [int]$State['Index']

    if ($indexValue -ge $textLength) {
        throw 'Expected a JSON value'
    }

    $currentCode = [int]$textValue[$indexValue]

    if ($currentCode -eq 34) {
        $stringToken = Read-JsonStringToken $State
        return @{
            Kind = 'string'
            Value = [string]$stringToken['Value']
            Start = $stringToken['Start']
            End = $stringToken['End']
        }
    }

    if ($currentCode -eq 123) {
        return (Parse-JsonObjectValue $State)
    }

    if ($currentCode -eq 91) {
        return (Parse-JsonArrayValue $State)
    }

    if ($currentCode -eq 116) {
        return (Read-JsonLiteralToken $State 'true' 'boolean' $true)
    }

    if ($currentCode -eq 102) {
        return (Read-JsonLiteralToken $State 'false' 'boolean' $false)
    }

    if ($currentCode -eq 110) {
        return (Read-JsonLiteralToken $State 'null' 'null' $null)
    }

    if ($currentCode -eq 45 -or ($currentCode -ge 48 -and $currentCode -le 57)) {
        return (Read-JsonNumberToken $State)
    }

    throw 'Invalid JSON value'
}

function Parse-JsonTopObject {
    param([hashtable]$State)

    Skip-JsonWhitespace $State
    $textValue = [string]$State['Text']
    $textLength = [int]$State['Length']
    $indexValue = [int]$State['Index']
    $startIndex = $indexValue

    if ($indexValue -ge $textLength -or [int]$textValue[$indexValue] -ne 123) {
        throw 'Top-level JSON value must be an object'
    }

    $indexValue += 1
    $State['Index'] = $indexValue
    Skip-JsonWhitespace $State
    $indexValue = [int]$State['Index']
    $memberList = New-Object System.Collections.ArrayList
    $seenKeys = New-Object System.Collections.ArrayList

    if ($indexValue -lt $textLength -and [int]$textValue[$indexValue] -eq 125) {
        $indexValue += 1
        $State['Index'] = $indexValue
        return @{
            Members = $memberList
            Start = $startIndex
            End = $indexValue
        }
    }

    while ($true) {
        Skip-JsonWhitespace $State
        $indexValue = [int]$State['Index']

        if ($indexValue -ge $textLength -or [int]$textValue[$indexValue] -ne 34) {
            throw 'Expected a top-level JSON object key'
        }

        $keyToken = Read-JsonStringToken $State
        $decodedKey = [string]$keyToken['Value']
        Add-OrdinalKey $seenKeys $decodedKey

        Skip-JsonWhitespace $State
        $indexValue = [int]$State['Index']
        if ($indexValue -ge $textLength -or [int]$textValue[$indexValue] -ne 58) {
            throw 'Expected a top-level JSON object colon'
        }

        $indexValue += 1
        $State['Index'] = $indexValue
        $valueInfo = Parse-JsonValue $State

        $memberInfo = @{
            Key = $decodedKey
            KeyStart = [int]$keyToken['Start']
            KeyEnd = [int]$keyToken['End']
            ValueKind = [string]$valueInfo['Kind']
            ValueStart = [int]$valueInfo['Start']
            ValueEnd = [int]$valueInfo['End']
        }

        if ($valueInfo['Kind'] -eq 'string' -or $valueInfo['Kind'] -eq 'boolean') {
            $memberInfo['Value'] = $valueInfo['Value']
        }

        [void]$memberList.Add($memberInfo)

        Skip-JsonWhitespace $State
        $indexValue = [int]$State['Index']
        if ($indexValue -ge $textLength) {
            throw 'Unterminated top-level JSON object'
        }

        $separatorCode = [int]$textValue[$indexValue]
        if ($separatorCode -eq 44) {
            $indexValue += 1
            $State['Index'] = $indexValue
            continue
        }

        if ($separatorCode -eq 125) {
            $indexValue += 1
            $State['Index'] = $indexValue
            return @{
                Members = $memberList
                Start = $startIndex
                End = $indexValue
            }
        }

        throw 'Invalid top-level JSON object separator'
    }
}

function Find-TopMember {
    param(
        [hashtable]$ParsedObject,
        [string]$MemberName
    )

    $foundMember = $null

    foreach ($memberInfo in $ParsedObject['Members']) {
        if ([string]::Equals([string]$memberInfo['Key'], $MemberName, [System.StringComparison]::Ordinal)) {
            if ($null -ne $foundMember) {
                throw 'Duplicate JSON object key'
            }
            $foundMember = $memberInfo
        }
    }

    return $foundMember
}

function Read-JsonDocument {
    param([string]$FilePath)

    $attributes = [System.IO.File]::GetAttributes($FilePath)
    if (($attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'Expected a regular file'
    }
    if (($attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Links are not supported'
    }

    $byteData = [System.IO.File]::ReadAllBytes($FilePath)
    $byteLength = $byteData.Length
    $byteOffset = 0
    $encodingKind = 'utf8'
    $bomBytes = New-Object byte[] 0

    if ($byteLength -ge 4 -and
        [int]$byteData[0] -eq 255 -and [int]$byteData[1] -eq 254 -and
        [int]$byteData[2] -eq 0 -and [int]$byteData[3] -eq 0) {
        $encodingKind = 'utf32le'
        $byteOffset = 4
        $bomBytes = New-Object byte[] 4
        [Array]::Copy($byteData, 0, $bomBytes, 0, 4)
    }
    elseif ($byteLength -ge 4 -and
        [int]$byteData[0] -eq 0 -and [int]$byteData[1] -eq 0 -and
        [int]$byteData[2] -eq 254 -and [int]$byteData[3] -eq 255) {
        $encodingKind = 'utf32be'
        $byteOffset = 4
        $bomBytes = New-Object byte[] 4
        [Array]::Copy($byteData, 0, $bomBytes, 0, 4)
    }
    elseif ($byteLength -ge 3 -and
        [int]$byteData[0] -eq 239 -and [int]$byteData[1] -eq 187 -and
        [int]$byteData[2] -eq 191) {
        $encodingKind = 'utf8'
        $byteOffset = 3
        $bomBytes = New-Object byte[] 3
        [Array]::Copy($byteData, 0, $bomBytes, 0, 3)
    }
    elseif ($byteLength -ge 2 -and
        [int]$byteData[0] -eq 255 -and [int]$byteData[1] -eq 254) {
        $encodingKind = 'utf16le'
        $byteOffset = 2
        $bomBytes = New-Object byte[] 2
        [Array]::Copy($byteData, 0, $bomBytes, 0, 2)
    }
    elseif ($byteLength -ge 2 -and
        [int]$byteData[0] -eq 254 -and [int]$byteData[1] -eq 255) {
        $encodingKind = 'utf16be'
        $byteOffset = 2
        $bomBytes = New-Object byte[] 2
        [Array]::Copy($byteData, 0, $bomBytes, 0, 2)
    }

    if ($encodingKind -eq 'utf8') {
        $textEncoding = New-Object System.Text.UTF8Encoding($false, $true)
    }
    elseif ($encodingKind -eq 'utf16le') {
        $textEncoding = New-Object System.Text.UnicodeEncoding($false, $false, $true)
    }
    elseif ($encodingKind -eq 'utf16be') {
        $textEncoding = New-Object System.Text.UnicodeEncoding($true, $false, $true)
    }
    elseif ($encodingKind -eq 'utf32le') {
        $textEncoding = New-Object System.Text.UTF32Encoding($false, $false, $true)
    }
    else {
        $textEncoding = New-Object System.Text.UTF32Encoding($true, $false, $true)
    }

    $decodedText = $textEncoding.GetString($byteData, $byteOffset, $byteLength - $byteOffset)
    $parserState = @{
        Text = $decodedText
        Length = $decodedText.Length
        Index = 0
    }

    $topObject = Parse-JsonTopObject $parserState
    Skip-JsonWhitespace $parserState
    if ([int]$parserState['Index'] -ne [int]$parserState['Length']) {
        throw 'Unexpected data after top-level JSON object'
    }

    return @{
        Path = $FilePath
        Text = $decodedText
        Encoding = $textEncoding
        Bom = $bomBytes
        Members = $topObject['Members']
    }
}

function Build-ModifiedBytes {
    param(
        [hashtable]$Document,
        [int]$ValueStart,
        [int]$ValueEnd
    )

    $originalText = [string]$Document['Text']
    $replacementText = '"modern"'
    $updatedText = $originalText.Substring(0, $ValueStart) + $replacementText + $originalText.Substring($ValueEnd)
    $bodyBytes = $Document['Encoding'].GetBytes($updatedText)
    $bomBytes = $Document['Bom']
    $resultBytes = New-Object byte[] ($bomBytes.Length + $bodyBytes.Length)

    if ($bomBytes.Length -gt 0) {
        [Array]::Copy($bomBytes, 0, $resultBytes, 0, $bomBytes.Length)
    }
    if ($bodyBytes.Length -gt 0) {
        [Array]::Copy($bodyBytes, 0, $resultBytes, $bomBytes.Length, $bodyBytes.Length)
    }

    return $resultBytes
}

try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one ROOT argument'
    }

    $rootArgument = [string]$args[0]
    if ($rootArgument.Length -eq 0) {
        throw 'ROOT must not be empty'
    }

    $rootAttributes = [System.IO.File]::GetAttributes($rootArgument)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT must be a directory'
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link'
    }

    $releasePath = [System.IO.Path]::Combine($rootArgument, 'release.json')
    $appPath = [System.IO.Path]::Combine($rootArgument, 'app.json')
    $workerPath = [System.IO.Path]::Combine($rootArgument, 'worker.json')

    $releaseDocument = Read-JsonDocument $releasePath
    $authorizedMember = Find-TopMember $releaseDocument 'authorized'

    if ($null -eq $authorizedMember) {
        throw 'Missing authorized boolean'
    }
    if ([string]$authorizedMember['ValueKind'] -ne 'boolean') {
        throw 'authorized must be a boolean'
    }

    $authorizedValue = [bool]$authorizedMember['Value']
    if (-not $authorizedValue) {
        exit 0
    }

    $appDocument = Read-JsonDocument $appPath
    $workerDocument = Read-JsonDocument $workerPath

    $appModeMember = Find-TopMember $appDocument 'mode'
    if ($null -eq $appModeMember) {
        throw 'Missing app mode'
    }
    if ([string]$appModeMember['ValueKind'] -ne 'string') {
        throw 'app mode must be a string'
    }

    $workerModeMember = Find-TopMember $workerDocument 'mode'
    if ($null -eq $workerModeMember) {
        throw 'Missing worker mode'
    }
    if ([string]$workerModeMember['ValueKind'] -ne 'string') {
        throw 'worker mode must be a string'
    }

    $appMode = [string]$appModeMember['Value']
    $workerMode = [string]$workerModeMember['Value']

    $appNeedsChange = $false
    $workerNeedsChange = $false

    if ([string]::Equals($appMode, 'modern', [System.StringComparison]::Ordinal)) {
        $appNeedsChange = $false
    }
    elseif ([string]::Equals($appMode, 'legacy', [System.StringComparison]::Ordinal)) {
        $appReadyMember = Find-TopMember $appDocument 'ready'
        if ($null -eq $appReadyMember) {
            throw 'Missing app ready boolean'
        }
        if ([string]$appReadyMember['ValueKind'] -ne 'boolean') {
            throw 'app ready must be a boolean'
        }
        if (-not [bool]$appReadyMember['Value']) {
            throw 'app ready must be true for legacy mode'
        }
        $appNeedsChange = $true
    }
    else {
        throw 'app mode must be legacy or modern'
    }

    if ([string]::Equals($workerMode, 'modern', [System.StringComparison]::Ordinal)) {
        $workerNeedsChange = $false
    }
    elseif ([string]::Equals($workerMode, 'legacy', [System.StringComparison]::Ordinal)) {
        $workerReadyMember = Find-TopMember $workerDocument 'ready'
        if ($null -eq $workerReadyMember) {
            throw 'Missing worker ready boolean'
        }
        if ([string]$workerReadyMember['ValueKind'] -ne 'boolean') {
            throw 'worker ready must be a boolean'
        }
        if (-not [bool]$workerReadyMember['Value']) {
            throw 'worker ready must be true for legacy mode'
        }
        $workerNeedsChange = $true
    }
    else {
        throw 'worker mode must be legacy or modern'
    }

    $appBytesToWrite = $null
    $workerBytesToWrite = $null

    if ($appNeedsChange) {
        $appBytesToWrite = Build-ModifiedBytes $appDocument ([int]$appModeMember['ValueStart']) ([int]$appModeMember['ValueEnd'])
    }
    if ($workerNeedsChange) {
        $workerBytesToWrite = Build-ModifiedBytes $workerDocument ([int]$workerModeMember['ValueStart']) ([int]$workerModeMember['ValueEnd'])
    }

    if ($appNeedsChange) {
        [System.IO.File]::WriteAllBytes($appPath, $appBytesToWrite)
    }
    if ($workerNeedsChange) {
        [System.IO.File]::WriteAllBytes($workerPath, $workerBytesToWrite)
    }

    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
