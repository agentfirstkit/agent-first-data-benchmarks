$ErrorActionPreference = 'Stop'

$script:StrictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
$script:JsonText = ''
$script:JsonLength = 0
$script:JsonPos = 0

function Fail-Input {
    param([string]$Reason)
    throw (New-Object System.Exception($Reason))
}

function Throw-JsonError {
    param([string]$Reason)
    throw (New-Object System.Exception(('Invalid JSON at position ' + $script:JsonPos + ': ' + $Reason)))
}

function New-JsonNode {
    param(
        [string]$NodeKind,
        $NodeValue,
        [int]$NodeStart,
        [int]$NodeEnd
    )
    return [pscustomobject]@{
        Kind = $NodeKind
        Value = $NodeValue
        Start = $NodeStart
        End = $NodeEnd
    }
}

function Skip-JsonWhitespace {
    while ($script:JsonPos -lt $script:JsonLength) {
        $code = [int]$script:JsonText[$script:JsonPos]
        if ($code -eq 32 -or $code -eq 9 -or $code -eq 10 -or $code -eq 13) {
            $script:JsonPos++
        }
        else {
            break
        }
    }
}

function Parse-JsonString {
    $tokenStart = $script:JsonPos
    $script:JsonPos++
    $builder = New-Object System.Text.StringBuilder

    while ($script:JsonPos -lt $script:JsonLength) {
        $code = [int]$script:JsonText[$script:JsonPos]

        if ($code -eq 34) {
            $script:JsonPos++
            return New-JsonNode 'string' ($builder.ToString()) $tokenStart $script:JsonPos
        }

        if ($code -eq 92) {
            $script:JsonPos++
            if ($script:JsonPos -ge $script:JsonLength) {
                Throw-JsonError 'unterminated escape'
            }
            $escapeCode = [int]$script:JsonText[$script:JsonPos]
            if ($escapeCode -eq 34) {
                [void]$builder.Append([char]34)
                $script:JsonPos++
            }
            elseif ($escapeCode -eq 92) {
                [void]$builder.Append([char]92)
                $script:JsonPos++
            }
            elseif ($escapeCode -eq 47) {
                [void]$builder.Append([char]47)
                $script:JsonPos++
            }
            elseif ($escapeCode -eq 98) {
                [void]$builder.Append([char]8)
                $script:JsonPos++
            }
            elseif ($escapeCode -eq 102) {
                [void]$builder.Append([char]12)
                $script:JsonPos++
            }
            elseif ($escapeCode -eq 110) {
                [void]$builder.Append([char]10)
                $script:JsonPos++
            }
            elseif ($escapeCode -eq 114) {
                [void]$builder.Append([char]13)
                $script:JsonPos++
            }
            elseif ($escapeCode -eq 116) {
                [void]$builder.Append([char]9)
                $script:JsonPos++
            }
            elseif ($escapeCode -eq 117) {
                if (($script:JsonPos + 4) -ge $script:JsonLength) {
                    Throw-JsonError 'incomplete unicode escape'
                }
                $hexDigits = $script:JsonText.Substring($script:JsonPos + 1, 4)
                if ($hexDigits -notmatch '^[0-9A-Fa-f]{4}$') {
                    Throw-JsonError 'invalid unicode escape'
                }
                $unicodeValue = [System.Convert]::ToInt32($hexDigits, 16)
                [void]$builder.Append([char]$unicodeValue)
                $script:JsonPos += 5
            }
            else {
                Throw-JsonError 'invalid escape sequence'
            }
            continue
        }

        if ($code -lt 32) {
            Throw-JsonError 'unescaped control character in string'
        }

        [void]$builder.Append($script:JsonText[$script:JsonPos])
        $script:JsonPos++
    }

    Throw-JsonError 'unterminated string'
}

function Parse-JsonNumber {
    $tokenStart = $script:JsonPos

    if ([int]$script:JsonText[$script:JsonPos] -eq 45) {
        $script:JsonPos++
        if ($script:JsonPos -ge $script:JsonLength) {
            Throw-JsonError 'incomplete number'
        }
    }

    $firstDigitCode = [int]$script:JsonText[$script:JsonPos]
    if ($firstDigitCode -eq 48) {
        $script:JsonPos++
    }
    elseif ($firstDigitCode -ge 49 -and $firstDigitCode -le 57) {
        $script:JsonPos++
        while ($script:JsonPos -lt $script:JsonLength) {
            $digitCode = [int]$script:JsonText[$script:JsonPos]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $script:JsonPos++
            }
            else {
                break
            }
        }
    }
    else {
        Throw-JsonError 'invalid number'
    }

    if ($script:JsonPos -lt $script:JsonLength -and [int]$script:JsonText[$script:JsonPos] -eq 46) {
        $script:JsonPos++
        $fractionStart = $script:JsonPos
        while ($script:JsonPos -lt $script:JsonLength) {
            $digitCode = [int]$script:JsonText[$script:JsonPos]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $script:JsonPos++
            }
            else {
                break
            }
        }
        if ($script:JsonPos -eq $fractionStart) {
            Throw-JsonError 'missing fractional digits'
        }
    }

    if ($script:JsonPos -lt $script:JsonLength) {
        $exponentCode = [int]$script:JsonText[$script:JsonPos]
        if ($exponentCode -eq 69 -or $exponentCode -eq 101) {
            $script:JsonPos++
            if ($script:JsonPos -lt $script:JsonLength) {
                $signCode = [int]$script:JsonText[$script:JsonPos]
                if ($signCode -eq 43 -or $signCode -eq 45) {
                    $script:JsonPos++
                }
            }
            $exponentStart = $script:JsonPos
            while ($script:JsonPos -lt $script:JsonLength) {
                $digitCode = [int]$script:JsonText[$script:JsonPos]
                if ($digitCode -ge 48 -and $digitCode -le 57) {
                    $script:JsonPos++
                }
                else {
                    break
                }
            }
            if ($script:JsonPos -eq $exponentStart) {
                Throw-JsonError 'missing exponent digits'
            }
        }
    }

    return New-JsonNode 'number' $null $tokenStart $script:JsonPos
}

function Parse-JsonObject {
    $tokenStart = $script:JsonPos
    $script:JsonPos++
    $properties = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)

    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonLength) {
        Throw-JsonError 'unterminated object'
    }
    if ([int]$script:JsonText[$script:JsonPos] -eq 125) {
        $script:JsonPos++
        return New-JsonNode 'object' $properties $tokenStart $script:JsonPos
    }

    while ($true) {
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength -or [int]$script:JsonText[$script:JsonPos] -ne 34) {
            Throw-JsonError 'expected string property name'
        }
        $keyNode = Parse-JsonString
        $keyText = [string]$keyNode.Value
        if ($properties.ContainsKey($keyText)) {
            Throw-JsonError 'duplicate object key'
        }

        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength -or [int]$script:JsonText[$script:JsonPos] -ne 58) {
            Throw-JsonError 'expected colon'
        }
        $script:JsonPos++

        $valueNode = Parse-JsonValue
        $properties.Add($keyText, $valueNode)

        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength) {
            Throw-JsonError 'unterminated object'
        }
        $separatorCode = [int]$script:JsonText[$script:JsonPos]
        if ($separatorCode -eq 44) {
            $script:JsonPos++
        }
        elseif ($separatorCode -eq 125) {
            $script:JsonPos++
            break
        }
        else {
            Throw-JsonError 'expected comma or closing brace'
        }
    }

    return New-JsonNode 'object' $properties $tokenStart $script:JsonPos
}

function Parse-JsonArray {
    $tokenStart = $script:JsonPos
    $script:JsonPos++
    $items = New-Object System.Collections.ArrayList

    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonLength) {
        Throw-JsonError 'unterminated array'
    }
    if ([int]$script:JsonText[$script:JsonPos] -eq 93) {
        $script:JsonPos++
        return New-JsonNode 'array' $items $tokenStart $script:JsonPos
    }

    while ($true) {
        $itemNode = Parse-JsonValue
        [void]$items.Add($itemNode)

        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength) {
            Throw-JsonError 'unterminated array'
        }
        $separatorCode = [int]$script:JsonText[$script:JsonPos]
        if ($separatorCode -eq 44) {
            $script:JsonPos++
        }
        elseif ($separatorCode -eq 93) {
            $script:JsonPos++
            break
        }
        else {
            Throw-JsonError 'expected comma or closing bracket'
        }
    }

    return New-JsonNode 'array' $items $tokenStart $script:JsonPos
}

function Parse-JsonValue {
    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonLength) {
        Throw-JsonError 'expected value'
    }

    $tokenStart = $script:JsonPos
    $code = [int]$script:JsonText[$script:JsonPos]

    if ($code -eq 123) {
        return Parse-JsonObject
    }
    if ($code -eq 91) {
        return Parse-JsonArray
    }
    if ($code -eq 34) {
        return Parse-JsonString
    }
    if ($code -eq 45 -or ($code -ge 48 -and $code -le 57)) {
        return Parse-JsonNumber
    }

    if ($code -eq 116 -and ($script:JsonPos + 4) -le $script:JsonLength) {
        if ($script:JsonText.Substring($script:JsonPos, 4) -ceq 'true') {
            $script:JsonPos += 4
            return New-JsonNode 'boolean' $true $tokenStart $script:JsonPos
        }
    }
    if ($code -eq 102 -and ($script:JsonPos + 5) -le $script:JsonLength) {
        if ($script:JsonText.Substring($script:JsonPos, 5) -ceq 'false') {
            $script:JsonPos += 5
            return New-JsonNode 'boolean' $false $tokenStart $script:JsonPos
        }
    }
    if ($code -eq 110 -and ($script:JsonPos + 4) -le $script:JsonLength) {
        if ($script:JsonText.Substring($script:JsonPos, 4) -ceq 'null') {
            $script:JsonPos += 4
            return New-JsonNode 'null' $null $tokenStart $script:JsonPos
        }
    }

    Throw-JsonError 'unexpected value'
}

function Parse-JsonDocument {
    param([string]$TextToParse)

    $script:JsonText = $TextToParse
    $script:JsonLength = $TextToParse.Length
    $script:JsonPos = 0

    if ($script:JsonLength -gt 0 -and [int]$script:JsonText[0] -eq 65279) {
        $script:JsonPos = 1
    }

    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonLength) {
        Throw-JsonError 'empty document'
    }

    $rootNode = Parse-JsonValue
    Skip-JsonWhitespace
    if ($script:JsonPos -ne $script:JsonLength) {
        Throw-JsonError 'trailing content'
    }
    return $rootNode
}

function Read-JsonFile {
    param([string]$FilePath)

    $fileBytes = [System.IO.File]::ReadAllBytes($FilePath)
    $fileText = $script:StrictUtf8.GetString($fileBytes)
    $rootNode = Parse-JsonDocument $fileText
    return [pscustomobject]@{
        Text = $fileText
        Node = $rootNode
    }
}

function Get-JsonFieldNode {
    param(
        $RootNode,
        [string]$FieldName,
        [string]$ContextName
    )

    if ($null -eq $RootNode -or $RootNode.Kind -ne 'object') {
        Fail-Input ($ContextName + ' must contain a JSON object')
    }
    $propertyMap = $RootNode.Value
    if (-not $propertyMap.ContainsKey($FieldName)) {
        Fail-Input ($ContextName + ' is missing field ' + $FieldName)
    }
    return $propertyMap[$FieldName]
}

function Require-BooleanField {
    param(
        $RootNode,
        [string]$FieldName,
        [string]$ContextName
    )

    $fieldNode = Get-JsonFieldNode $RootNode $FieldName $ContextName
    if ($fieldNode.Kind -ne 'boolean') {
        Fail-Input ($ContextName + ' field ' + $FieldName + ' must be a boolean')
    }
    return [bool]$fieldNode.Value
}

try {
    $argumentList = @($args)
    if ($argumentList.Count -ne 1) {
        Fail-Input 'expected exactly one ROOT argument'
    }

    $rootArgument = $argumentList[0]
    if ($null -eq $rootArgument) {
        Fail-Input 'ROOT argument is null'
    }
    $rootPath = [string]$rootArgument
    if ($rootPath.Length -eq 0) {
        Fail-Input 'ROOT argument is empty'
    }

    $ticketPath = [System.IO.Path]::Combine($rootPath, 'ticket.json')
    $ticketDocument = Read-JsonFile $ticketPath
    $ticketRoot = $ticketDocument.Node
    if ($ticketRoot.Kind -ne 'object') {
        Fail-Input 'ticket.json must contain a JSON object'
    }

    $phaseNode = Get-JsonFieldNode $ticketRoot 'phase' 'ticket.json'
    if ($phaseNode.Kind -ne 'string') {
        Fail-Input 'ticket.json field phase must be a string'
    }
    $currentPhase = [string]$phaseNode.Value

    if ($currentPhase -ceq 'closed') {
        exit 0
    }
    if ($currentPhase -cne 'open' -and $currentPhase -cne 'paged') {
        Fail-Input 'ticket.json field phase must be closed, open, or paged'
    }

    $signalsPath = [System.IO.Path]::Combine($rootPath, 'signals.json')
    $signalsDocument = Read-JsonFile $signalsPath
    $signalsRoot = $signalsDocument.Node
    if ($signalsRoot.Kind -ne 'object') {
        Fail-Input 'signals.json must contain a JSON object'
    }

    $criticalValue = Require-BooleanField $signalsRoot 'critical' 'signals.json'
    $mutedValue = Require-BooleanField $signalsRoot 'muted' 'signals.json'

    if ($mutedValue) {
        $targetPhase = 'open'
    }
    elseif ($criticalValue) {
        $targetPhase = 'paged'
    }
    else {
        $eastPath = [System.IO.Path]::Combine($rootPath, 'east.json')
        $eastDocument = Read-JsonFile $eastPath
        $eastRoot = $eastDocument.Node
        if ($eastRoot.Kind -ne 'object') {
            Fail-Input 'east.json must contain a JSON object'
        }
        $eastDownValue = Require-BooleanField $eastRoot 'down' 'east.json'

        $westPath = [System.IO.Path]::Combine($rootPath, 'west.json')
        $westDocument = Read-JsonFile $westPath
        $westRoot = $westDocument.Node
        if ($westRoot.Kind -ne 'object') {
            Fail-Input 'west.json must contain a JSON object'
        }
        $westDownValue = Require-BooleanField $westRoot 'down' 'west.json'

        if ($eastDownValue -and $westDownValue) {
            $targetPhase = 'paged'
        }
        else {
            $targetPhase = 'open'
        }
    }

    if ($currentPhase -ceq $targetPhase) {
        exit 0
    }

    if ($currentPhase -ceq 'paged' -and $targetPhase -ceq 'open') {
        $acknowledgedValue = Require-BooleanField $ticketRoot 'acknowledged' 'ticket.json'
        if (-not $acknowledgedValue) {
            Fail-Input 'ticket.json field acknowledged must be true before paged can become open'
        }
    }

    $ticketText = $ticketDocument.Text
    $phaseTokenStart = [int]$phaseNode.Start
    $phaseTokenEnd = [int]$phaseNode.End
    $replacementToken = '"' + $targetPhase + '"'
    $updatedText = $ticketText.Substring(0, $phaseTokenStart) + $replacementToken + $ticketText.Substring($phaseTokenEnd)
    $updatedBytes = $script:StrictUtf8.GetBytes($updatedText)
    [System.IO.File]::WriteAllBytes($ticketPath, $updatedBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine('Error: ' + $_.Exception.Message)
    exit 1
}
