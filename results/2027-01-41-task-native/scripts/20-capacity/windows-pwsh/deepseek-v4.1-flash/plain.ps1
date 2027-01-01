$ErrorActionPreference = 'Stop'

$script:JText = ''
$script:JPos = 0
$script:JLen = 0

function Skip-JsonWs {
    while ($script:JPos -lt $script:JLen) {
        $wsCode = [int][char]$script:JText[$script:JPos]
        if ($wsCode -eq 0x20 -or $wsCode -eq 0x09 -or $wsCode -eq 0x0A -or $wsCode -eq 0x0D) {
            $script:JPos++
        }
        else {
            break
        }
    }
}

function Read-JsonHex4 {
    if (($script:JPos + 4) -gt $script:JLen) {
        throw 'Invalid unicode escape'
    }
    $hexValue = 0
    for ($hexOffset = 0; $hexOffset -lt 4; $hexOffset++) {
        $hexCode = [int][char]$script:JText[$script:JPos + $hexOffset]
        if ($hexCode -ge 48 -and $hexCode -le 57) {
            $hexDigit = $hexCode - 48
        }
        elseif ($hexCode -ge 65 -and $hexCode -le 70) {
            $hexDigit = $hexCode - 55
        }
        elseif ($hexCode -ge 97 -and $hexCode -le 102) {
            $hexDigit = $hexCode - 87
        }
        else {
            throw 'Invalid unicode escape'
        }
        $hexValue = ($hexValue * 16) + $hexDigit
    }
    $script:JPos += 4
    return $hexValue
}

function Read-JsonString {
    $strStart = $script:JPos
    if ($strStart -ge $script:JLen -or [int][char]$script:JText[$strStart] -ne 34) {
        throw 'Expected JSON string'
    }
    $script:JPos++
    $strBuilder = [System.Text.StringBuilder]::new()
    while ($true) {
        if ($script:JPos -ge $script:JLen) {
            throw 'Unterminated JSON string'
        }
        $charCode = [int][char]$script:JText[$script:JPos]
        if ($charCode -eq 34) {
            $script:JPos++
            $strEnd = $script:JPos
            return [pscustomobject]@{
                Kind = 'string'
                Value = $strBuilder.ToString()
                Start = $strStart
                End = $strEnd
                Raw = $null
                IsInteger = $false
            }
        }
        elseif ($charCode -eq 92) {
            $script:JPos++
            if ($script:JPos -ge $script:JLen) {
                throw 'Unterminated escape sequence'
            }
            $escCode = [int][char]$script:JText[$script:JPos]
            $script:JPos++
            if ($escCode -eq 34) {
                [void]$strBuilder.Append([char]34)
            }
            elseif ($escCode -eq 92) {
                [void]$strBuilder.Append([char]92)
            }
            elseif ($escCode -eq 47) {
                [void]$strBuilder.Append([char]47)
            }
            elseif ($escCode -eq 98) {
                [void]$strBuilder.Append([char]8)
            }
            elseif ($escCode -eq 102) {
                [void]$strBuilder.Append([char]12)
            }
            elseif ($escCode -eq 110) {
                [void]$strBuilder.Append([char]10)
            }
            elseif ($escCode -eq 114) {
                [void]$strBuilder.Append([char]13)
            }
            elseif ($escCode -eq 116) {
                [void]$strBuilder.Append([char]9)
            }
            elseif ($escCode -eq 117) {
                $unicodeCode = Read-JsonHex4
                [void]$strBuilder.Append([char]$unicodeCode)
            }
            else {
                throw 'Invalid escape sequence'
            }
        }
        elseif ($charCode -lt 0x20) {
            throw 'Unescaped control character in JSON string'
        }
        else {
            [void]$strBuilder.Append([char]$charCode)
            $script:JPos++
        }
    }
}

function Read-JsonNumber {
    $numStart = $script:JPos
    $numIsInteger = $true

    if ($script:JPos -lt $script:JLen -and [int][char]$script:JText[$script:JPos] -eq 45) {
        $script:JPos++
        if ($script:JPos -ge $script:JLen) {
            throw 'Invalid JSON number'
        }
    }

    if ($script:JPos -ge $script:JLen) {
        throw 'Invalid JSON number'
    }

    $firstNumCode = [int][char]$script:JText[$script:JPos]
    if ($firstNumCode -eq 48) {
        $script:JPos++
        if ($script:JPos -lt $script:JLen) {
            $afterZeroCode = [int][char]$script:JText[$script:JPos]
            if ($afterZeroCode -ge 48 -and $afterZeroCode -le 57) {
                throw 'Invalid leading zero in JSON number'
            }
        }
    }
    elseif ($firstNumCode -ge 49 -and $firstNumCode -le 57) {
        $script:JPos++
        while ($script:JPos -lt $script:JLen) {
            $digitCode = [int][char]$script:JText[$script:JPos]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $script:JPos++
            }
            else {
                break
            }
        }
    }
    else {
        throw 'Invalid JSON number'
    }

    if ($script:JPos -lt $script:JLen -and [int][char]$script:JText[$script:JPos] -eq 46) {
        $numIsInteger = $false
        $script:JPos++
        if ($script:JPos -ge $script:JLen) {
            throw 'Invalid JSON fraction'
        }
        $fracCode = [int][char]$script:JText[$script:JPos]
        if ($fracCode -lt 48 -or $fracCode -gt 57) {
            throw 'Invalid JSON fraction'
        }
        while ($script:JPos -lt $script:JLen) {
            $digitCode = [int][char]$script:JText[$script:JPos]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $script:JPos++
            }
            else {
                break
            }
        }
    }

    if ($script:JPos -lt $script:JLen) {
        $expLeaderCode = [int][char]$script:JText[$script:JPos]
        if ($expLeaderCode -eq 101 -or $expLeaderCode -eq 69) {
            $numIsInteger = $false
            $script:JPos++
            if ($script:JPos -lt $script:JLen) {
                $expSignCode = [int][char]$script:JText[$script:JPos]
                if ($expSignCode -eq 43 -or $expSignCode -eq 45) {
                    $script:JPos++
                }
            }
            if ($script:JPos -ge $script:JLen) {
                throw 'Invalid JSON exponent'
            }
            $expFirstDigit = [int][char]$script:JText[$script:JPos]
            if ($expFirstDigit -lt 48 -or $expFirstDigit -gt 57) {
                throw 'Invalid JSON exponent'
            }
            while ($script:JPos -lt $script:JLen) {
                $digitCode = [int][char]$script:JText[$script:JPos]
                if ($digitCode -ge 48 -and $digitCode -le 57) {
                    $script:JPos++
                }
                else {
                    break
                }
            }
        }
    }

    $numEnd = $script:JPos
    $numRaw = $script:JText.Substring($numStart, $numEnd - $numStart)
    return [pscustomobject]@{
        Kind = 'number'
        Value = $null
        Start = $numStart
        End = $numEnd
        Raw = $numRaw
        IsInteger = $numIsInteger
    }
}

function Read-JsonObject {
    $objStart = $script:JPos
    $script:JPos++
    $objDict = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)

    Skip-JsonWs
    if ($script:JPos -ge $script:JLen) {
        throw 'Unterminated JSON object'
    }
    if ([int][char]$script:JText[$script:JPos] -eq 125) {
        $script:JPos++
        return [pscustomobject]@{
            Kind = 'object'
            Value = $objDict
            Start = $objStart
            End = $script:JPos
            Raw = $null
            IsInteger = $false
        }
    }

    while ($true) {
        Skip-JsonWs
        if ($script:JPos -ge $script:JLen -or [int][char]$script:JText[$script:JPos] -ne 34) {
            throw 'Expected JSON object key'
        }
        $keyToken = Read-JsonString
        $decodedKey = [string]$keyToken.Value
        if ($objDict.ContainsKey($decodedKey)) {
            throw 'Duplicate JSON key'
        }
        Skip-JsonWs
        if ($script:JPos -ge $script:JLen -or [int][char]$script:JText[$script:JPos] -ne 58) {
            throw 'Expected colon in JSON object'
        }
        $script:JPos++
        $memberToken = Read-JsonValue
        $objDict.Add($decodedKey, $memberToken)

        Skip-JsonWs
        if ($script:JPos -ge $script:JLen) {
            throw 'Unterminated JSON object'
        }
        $objSepCode = [int][char]$script:JText[$script:JPos]
        if ($objSepCode -eq 44) {
            $script:JPos++
            continue
        }
        elseif ($objSepCode -eq 125) {
            $script:JPos++
            return [pscustomobject]@{
                Kind = 'object'
                Value = $objDict
                Start = $objStart
                End = $script:JPos
                Raw = $null
                IsInteger = $false
            }
        }
        else {
            throw 'Expected comma or closing brace in JSON object'
        }
    }
}

function Read-JsonArray {
    $arrStart = $script:JPos
    $script:JPos++
    $arrList = [System.Collections.Generic.List[object]]::new()

    Skip-JsonWs
    if ($script:JPos -ge $script:JLen) {
        throw 'Unterminated JSON array'
    }
    if ([int][char]$script:JText[$script:JPos] -eq 93) {
        $script:JPos++
        return [pscustomobject]@{
            Kind = 'array'
            Value = $arrList
            Start = $arrStart
            End = $script:JPos
            Raw = $null
            IsInteger = $false
        }
    }

    while ($true) {
        $elementToken = Read-JsonValue
        $arrList.Add($elementToken)

        Skip-JsonWs
        if ($script:JPos -ge $script:JLen) {
            throw 'Unterminated JSON array'
        }
        $arrSepCode = [int][char]$script:JText[$script:JPos]
        if ($arrSepCode -eq 44) {
            $script:JPos++
            continue
        }
        elseif ($arrSepCode -eq 93) {
            $script:JPos++
            return [pscustomobject]@{
                Kind = 'array'
                Value = $arrList
                Start = $arrStart
                End = $script:JPos
                Raw = $null
                IsInteger = $false
            }
        }
        else {
            throw 'Expected comma or closing bracket in JSON array'
        }
    }
}

function Read-JsonValue {
    Skip-JsonWs
    if ($script:JPos -ge $script:JLen) {
        throw 'Unexpected end of JSON'
    }
    $valueCode = [int][char]$script:JText[$script:JPos]

    if ($valueCode -eq 34) {
        $stringToken = Read-JsonString
        return $stringToken
    }
    elseif ($valueCode -eq 123) {
        $objectToken = Read-JsonObject
        return $objectToken
    }
    elseif ($valueCode -eq 91) {
        $arrayToken = Read-JsonArray
        return $arrayToken
    }
    elseif ($valueCode -eq 45 -or ($valueCode -ge 48 -and $valueCode -le 57)) {
        $numberToken = Read-JsonNumber
        return $numberToken
    }
    elseif ($valueCode -eq 116) {
        if (($script:JPos + 4) -le $script:JLen -and $script:JText.Substring($script:JPos, 4) -ceq 'true') {
            $litStart = $script:JPos
            $script:JPos += 4
            return [pscustomobject]@{
                Kind = 'bool'
                Value = $true
                Start = $litStart
                End = $script:JPos
                Raw = $null
                IsInteger = $false
            }
        }
        throw 'Invalid JSON literal'
    }
    elseif ($valueCode -eq 102) {
        if (($script:JPos + 5) -le $script:JLen -and $script:JText.Substring($script:JPos, 5) -ceq 'false') {
            $litStart = $script:JPos
            $script:JPos += 5
            return [pscustomobject]@{
                Kind = 'bool'
                Value = $false
                Start = $litStart
                End = $script:JPos
                Raw = $null
                IsInteger = $false
            }
        }
        throw 'Invalid JSON literal'
    }
    elseif ($valueCode -eq 110) {
        if (($script:JPos + 4) -le $script:JLen -and $script:JText.Substring($script:JPos, 4) -ceq 'null') {
            $litStart = $script:JPos
            $script:JPos += 4
            return [pscustomobject]@{
                Kind = 'null'
                Value = $null
                Start = $litStart
                End = $script:JPos
                Raw = $null
                IsInteger = $false
            }
        }
        throw 'Invalid JSON literal'
    }

    throw 'Invalid JSON value'
}

function Parse-JsonText {
    param([string]$SourceText)
    $script:JText = $SourceText
    $script:JPos = 0
    $script:JLen = $SourceText.Length
    $parsedRoot = Read-JsonValue
    Skip-JsonWs
    if ($script:JPos -ne $script:JLen) {
        throw 'Unexpected trailing data in JSON'
    }
    return $parsedRoot
}

function Read-Utf8JsonFile {
    param([string]$LiteralFilePath)
    $fileBytes = [System.IO.File]::ReadAllBytes($LiteralFilePath)
    $fileHasBom = $false
    if ($fileBytes.Length -ge 3 -and $fileBytes[0] -eq 0xEF -and $fileBytes[1] -eq 0xBB -and $fileBytes[2] -eq 0xBF) {
        $fileHasBom = $true
    }

    if ($fileHasBom) {
        $payloadLength = $fileBytes.Length - 3
        $filePayload = [byte[]]::new($payloadLength)
        if ($payloadLength -gt 0) {
            [Array]::Copy($fileBytes, 3, $filePayload, 0, $payloadLength)
        }
    }
    else {
        $filePayload = $fileBytes
    }

    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $decodedText = $strictUtf8.GetString($filePayload)
    return [pscustomobject]@{
        Bytes = $fileBytes
        HasBom = $fileHasBom
        Text = $decodedText
    }
}

function Test-RegularFile {
    param([string]$LiteralFilePath)
    if (-not [System.IO.File]::Exists($LiteralFilePath)) {
        throw 'Required input file does not exist'
    }
    $fileAttrs = [System.IO.File]::GetAttributes($LiteralFilePath)
    if (($fileAttrs -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'Required input is not a regular file'
    }
    if (($fileAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Links are not allowed for input files'
    }
}

function Get-TopLevelObjectDictionary {
    param(
        [object]$RootToken,
        [string]$InputName
    )
    if ($null -eq $RootToken -or $RootToken.Kind -ne 'object') {
        throw ($InputName + ' top-level JSON value must be an object')
    }
    return $RootToken.Value
}

function Get-LoadInteger {
    param(
        [object]$LoadsDictionary,
        [string]$FieldName
    )
    if (-not $LoadsDictionary.ContainsKey($FieldName)) {
        throw ('Missing field in loads.json: ' + $FieldName)
    }
    $fieldToken = $LoadsDictionary[$FieldName]
    if ($null -eq $fieldToken -or $fieldToken.Kind -ne 'number' -or -not $fieldToken.IsInteger) {
        throw ('Field must be a JSON integer in loads.json: ' + $FieldName)
    }
    $fieldRaw = [string]$fieldToken.Raw
    if ($fieldRaw.Length -eq 0 -or [int][char]$fieldRaw[0] -eq 45) {
        throw ('Field out of range in loads.json: ' + $FieldName)
    }
    if ($fieldRaw.Length -gt 4) {
        throw ('Field out of range in loads.json: ' + $FieldName)
    }
    $fieldNumber = [int]::Parse($fieldRaw, [System.Globalization.NumberStyles]::None, [System.Globalization.CultureInfo]::InvariantCulture)
    if ($fieldNumber -lt 0 -or $fieldNumber -gt 9999) {
        throw ('Field out of range in loads.json: ' + $FieldName)
    }
    return $fieldNumber
}

try {
    if ($args.Count -lt 1 -or $null -eq $args[0]) {
        throw 'ROOT argument is required'
    }
    $rootInput = [string]$args[0]
    if ($rootInput.Length -eq 0) {
        throw 'ROOT argument is empty'
    }

    $rootFullPath = [System.IO.Path]::GetFullPath($rootInput)
    if (-not [System.IO.Directory]::Exists($rootFullPath)) {
        throw 'ROOT directory does not exist'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootFullPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT is not a directory'
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Links are not allowed for ROOT'
    }

    $queuePath = [System.IO.Path]::Combine($rootFullPath, 'queue.json')
    $loadsPath = [System.IO.Path]::Combine($rootFullPath, 'loads.json')

    Test-RegularFile -LiteralFilePath $queuePath

    $queueFile = Read-Utf8JsonFile -LiteralFilePath $queuePath
    $queueRoot = Parse-JsonText -SourceText $queueFile.Text
    $queueDictionary = Get-TopLevelObjectDictionary -RootToken $queueRoot -InputName 'queue.json'

    if (-not $queueDictionary.ContainsKey('state')) {
        throw 'Missing state field in queue.json'
    }
    $stateToken = $queueDictionary['state']
    if ($null -eq $stateToken -or $stateToken.Kind -ne 'string') {
        throw 'queue.json state must be a string'
    }
    $oldState = [string]$stateToken.Value
    if ($oldState -ceq 'closed') {
        exit 0
    }
    if ($oldState -cne 'open' -and $oldState -cne 'full') {
        throw 'queue.json state must be closed, open, or full'
    }

    Test-RegularFile -LiteralFilePath $loadsPath
    $loadsFile = Read-Utf8JsonFile -LiteralFilePath $loadsPath
    $loadsRoot = Parse-JsonText -SourceText $loadsFile.Text
    $loadsDictionary = Get-TopLevelObjectDictionary -RootToken $loadsRoot -InputName 'loads.json'

    $leftValue = Get-LoadInteger -LoadsDictionary $loadsDictionary -FieldName 'left'
    $rightValue = Get-LoadInteger -LoadsDictionary $loadsDictionary -FieldName 'right'
    $limitValue = Get-LoadInteger -LoadsDictionary $loadsDictionary -FieldName 'limit'

    if (($leftValue + $rightValue) -ge $limitValue) {
        $newState = 'full'
    }
    else {
        $newState = 'open'
    }

    if ($newState -cne $oldState) {
        $recheckBytes = [System.IO.File]::ReadAllBytes($queuePath)
        if ($recheckBytes.Length -ne $queueFile.Bytes.Length) {
            throw 'queue.json changed before update'
        }
        for ($byteIndex = 0; $byteIndex -lt $recheckBytes.Length; $byteIndex++) {
            if ($recheckBytes[$byteIndex] -ne $queueFile.Bytes[$byteIndex]) {
                throw 'queue.json changed before update'
            }
        }

        $recheckFile = Read-Utf8JsonFile -LiteralFilePath $queuePath
        $recheckRoot = Parse-JsonText -SourceText $recheckFile.Text
        $recheckDictionary = Get-TopLevelObjectDictionary -RootToken $recheckRoot -InputName 'queue.json'
        if (-not $recheckDictionary.ContainsKey('state')) {
            throw 'Missing state field in queue.json during update'
        }
        $recheckStateToken = $recheckDictionary['state']
        if ($null -eq $recheckStateToken -or $recheckStateToken.Kind -ne 'string') {
            throw 'queue.json state must be a string during update'
        }
        if ([string]$recheckStateToken.Value -cne $oldState) {
            throw 'queue.json old state changed before update'
        }

        $newLiteral = '"' + $newState + '"'
        $updatedText = $queueFile.Text.Substring(0, $stateToken.Start) + $newLiteral + $queueFile.Text.Substring($stateToken.End)
        $payloadEncoder = [System.Text.UTF8Encoding]::new($false, $true)
        $updatedPayload = $payloadEncoder.GetBytes($updatedText)

        if ($queueFile.HasBom) {
            $updatedBytes = [byte[]]::new(3 + $updatedPayload.Length)
            $updatedBytes[0] = 0xEF
            $updatedBytes[1] = 0xBB
            $updatedBytes[2] = 0xBF
            if ($updatedPayload.Length -gt 0) {
                [Array]::Copy($updatedPayload, 0, $updatedBytes, 3, $updatedPayload.Length)
            }
        }
        else {
            $updatedBytes = $updatedPayload
        }

        [System.IO.File]::WriteAllBytes($queuePath, $updatedBytes)
    }

    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
