$ErrorActionPreference = 'Stop'

function New-JsonNode {
    param(
        [string]$kind,
        [object]$nodeValue,
        [int]$startPos,
        [int]$endPos
    )
    return [pscustomobject]@{
        Kind  = $kind
        Value = $nodeValue
        Start = $startPos
        End   = $endPos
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

function Get-JsonHexValue {
    param([char]$hexChar)
    $code = [int]$hexChar
    if ($code -ge 48 -and $code -le 57) { return $code - 48 }
    if ($code -ge 65 -and $code -le 70) { return $code - 55 }
    if ($code -ge 97 -and $code -le 102) { return $code - 87 }
    throw 'Invalid hexadecimal digit in Unicode escape'
}

function Parse-JsonString {
    $startPos = $script:JsonPos
    $script:JsonPos++
    $builder = [System.Text.StringBuilder]::new()

    while ($script:JsonPos -lt $script:JsonLength) {
        $ch = $script:JsonText[$script:JsonPos]
        $code = [int]$ch

        if ($code -eq 34) {
            $script:JsonPos++
            return (New-JsonNode 'string' $builder.ToString() $startPos $script:JsonPos)
        }

        if ($code -eq 92) {
            $script:JsonPos++
            if ($script:JsonPos -ge $script:JsonLength) {
                throw 'Unterminated escape sequence'
            }
            $escapeCode = [int]$script:JsonText[$script:JsonPos]
            $script:JsonPos++

            if ($escapeCode -eq 34) {
                [void]$builder.Append([char]34)
            }
            elseif ($escapeCode -eq 92) {
                [void]$builder.Append([char]92)
            }
            elseif ($escapeCode -eq 47) {
                [void]$builder.Append([char]47)
            }
            elseif ($escapeCode -eq 98) {
                [void]$builder.Append([char]8)
            }
            elseif ($escapeCode -eq 102) {
                [void]$builder.Append([char]12)
            }
            elseif ($escapeCode -eq 110) {
                [void]$builder.Append([char]10)
            }
            elseif ($escapeCode -eq 114) {
                [void]$builder.Append([char]13)
            }
            elseif ($escapeCode -eq 116) {
                [void]$builder.Append([char]9)
            }
            elseif ($escapeCode -eq 117) {
                if ($script:JsonPos + 4 -gt $script:JsonLength) {
                    throw 'Incomplete Unicode escape'
                }
                $h1 = Get-JsonHexValue $script:JsonText[$script:JsonPos]
                $h2 = Get-JsonHexValue $script:JsonText[$script:JsonPos + 1]
                $h3 = Get-JsonHexValue $script:JsonText[$script:JsonPos + 2]
                $h4 = Get-JsonHexValue $script:JsonText[$script:JsonPos + 3]
                $script:JsonPos += 4
                $unicodeCode = ($h1 * 4096) + ($h2 * 256) + ($h3 * 16) + $h4
                [void]$builder.Append([char]$unicodeCode)
            }
            else {
                throw 'Invalid escape sequence'
            }
        }
        elseif ($code -lt 32) {
            throw 'Unescaped control character in string'
        }
        else {
            [void]$builder.Append($ch)
            $script:JsonPos++
        }
    }

    throw 'Unterminated JSON string'
}

function Parse-JsonNumber {
    $startPos = $script:JsonPos
    $length = $script:JsonLength

    if ($script:JsonPos -ge $length) { throw 'Incomplete number' }
    $code = [int]$script:JsonText[$script:JsonPos]
    if ($code -eq 45) {
        $script:JsonPos++
        if ($script:JsonPos -ge $length) { throw 'Incomplete number' }
        $code = [int]$script:JsonText[$script:JsonPos]
    }

    if ($code -eq 48) {
        $script:JsonPos++
    }
    elseif ($code -ge 49 -and $code -le 57) {
        $script:JsonPos++
        while ($script:JsonPos -lt $length) {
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
        throw 'Invalid number'
    }

    if ($script:JsonPos -lt $length -and [int]$script:JsonText[$script:JsonPos] -eq 46) {
        $script:JsonPos++
        if ($script:JsonPos -ge $length) { throw 'Invalid number fraction' }
        $digitCode = [int]$script:JsonText[$script:JsonPos]
        if ($digitCode -lt 48 -or $digitCode -gt 57) { throw 'Invalid number fraction' }
        while ($script:JsonPos -lt $length) {
            $digitCode = [int]$script:JsonText[$script:JsonPos]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $script:JsonPos++
            }
            else {
                break
            }
        }
    }

    if ($script:JsonPos -lt $length) {
        $expCode = [int]$script:JsonText[$script:JsonPos]
        if ($expCode -eq 69 -or $expCode -eq 101) {
            $script:JsonPos++
            if ($script:JsonPos -ge $length) { throw 'Invalid number exponent' }
            $signCode = [int]$script:JsonText[$script:JsonPos]
            if ($signCode -eq 43 -or $signCode -eq 45) {
                $script:JsonPos++
                if ($script:JsonPos -ge $length) { throw 'Invalid number exponent' }
            }
            $digitCode = [int]$script:JsonText[$script:JsonPos]
            if ($digitCode -lt 48 -or $digitCode -gt 57) { throw 'Invalid number exponent' }
            while ($script:JsonPos -lt $length) {
                $digitCode = [int]$script:JsonText[$script:JsonPos]
                if ($digitCode -ge 48 -and $digitCode -le 57) {
                    $script:JsonPos++
                }
                else {
                    break
                }
            }
        }
    }

    return (New-JsonNode 'number' $null $startPos $script:JsonPos)
}

function Parse-JsonLiteral {
    param(
        [string]$literalText,
        [string]$kind,
        [object]$nodeValue
    )
    $literalLength = $literalText.Length
    if ($script:JsonPos + $literalLength -gt $script:JsonLength) {
        throw 'Invalid literal'
    }
    $startPos = $script:JsonPos
    for ($idx = 0; $idx -lt $literalLength; $idx++) {
        if ($script:JsonText[$script:JsonPos + $idx] -cne $literalText[$idx]) {
            throw 'Invalid literal'
        }
    }
    $script:JsonPos += $literalLength
    return (New-JsonNode $kind $nodeValue $startPos $script:JsonPos)
}

function Parse-JsonArray {
    $startPos = $script:JsonPos
    $script:JsonPos++
    $items = [System.Collections.Generic.List[object]]::new()
    Skip-JsonWhitespace

    if ($script:JsonPos -lt $script:JsonLength -and [int]$script:JsonText[$script:JsonPos] -eq 93) {
        $script:JsonPos++
        return (New-JsonNode 'array' $items $startPos $script:JsonPos)
    }

    while ($true) {
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength) {
            throw 'Unterminated array'
        }
        $itemNode = Parse-JsonValue
        [void]$items.Add($itemNode)
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength) {
            throw 'Unterminated array'
        }
        $separatorCode = [int]$script:JsonText[$script:JsonPos]
        if ($separatorCode -eq 44) {
            $script:JsonPos++
            continue
        }
        if ($separatorCode -eq 93) {
            $script:JsonPos++
            break
        }
        throw 'Invalid array separator'
    }

    return (New-JsonNode 'array' $items $startPos $script:JsonPos)
}

function Parse-JsonObject {
    $startPos = $script:JsonPos
    $script:JsonPos++
    $properties = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    Skip-JsonWhitespace

    if ($script:JsonPos -lt $script:JsonLength -and [int]$script:JsonText[$script:JsonPos] -eq 125) {
        $script:JsonPos++
        return (New-JsonNode 'object' $properties $startPos $script:JsonPos)
    }

    while ($true) {
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength) {
            throw 'Unterminated object'
        }
        if ([int]$script:JsonText[$script:JsonPos] -ne 34) {
            throw 'Object key must be a string'
        }
        $keyNode = Parse-JsonString
        $keyName = [string]$keyNode.Value
        if ($properties.ContainsKey($keyName)) {
            throw 'Duplicate JSON object key'
        }
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength -or [int]$script:JsonText[$script:JsonPos] -ne 58) {
            throw 'Missing object colon'
        }
        $script:JsonPos++
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength) {
            throw 'Missing object value'
        }
        $propertyNode = Parse-JsonValue
        $properties.Add($keyName, $propertyNode)
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength) {
            throw 'Unterminated object'
        }
        $separatorCode = [int]$script:JsonText[$script:JsonPos]
        if ($separatorCode -eq 44) {
            $script:JsonPos++
            continue
        }
        if ($separatorCode -eq 125) {
            $script:JsonPos++
            break
        }
        throw 'Invalid object separator'
    }

    return (New-JsonNode 'object' $properties $startPos $script:JsonPos)
}

function Parse-JsonValue {
    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonLength) {
        throw 'Missing JSON value'
    }
    $code = [int]$script:JsonText[$script:JsonPos]

    if ($code -eq 123) { return (Parse-JsonObject) }
    if ($code -eq 91) { return (Parse-JsonArray) }
    if ($code -eq 34) { return (Parse-JsonString) }
    if ($code -eq 116) { return (Parse-JsonLiteral 'true' 'boolean' $true) }
    if ($code -eq 102) { return (Parse-JsonLiteral 'false' 'boolean' $false) }
    if ($code -eq 110) { return (Parse-JsonLiteral 'null' 'null' $null) }
    if ($code -eq 45 -or ($code -ge 48 -and $code -le 57)) {
        return (Parse-JsonNumber)
    }
    throw 'Invalid JSON value'
}

function Parse-JsonDocument {
    param([string]$documentText)
    $script:JsonText = $documentText
    $script:JsonLength = $documentText.Length
    $script:JsonPos = 0

    if ($script:JsonLength -gt 0 -and [int]$documentText[0] -eq 0xFEFF) {
        $script:JsonPos = 1
    }

    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonLength) {
        throw 'Empty JSON document'
    }
    $rootNode = Parse-JsonValue
    Skip-JsonWhitespace
    if ($script:JsonPos -ne $script:JsonLength) {
        throw 'Trailing content after JSON value'
    }
    return $rootNode
}

function Read-JsonDocument {
    param([string]$literalPath)
    if (-not [System.IO.File]::Exists($literalPath)) {
        throw 'Required file is missing'
    }
    $byteData = [System.IO.File]::ReadAllBytes($literalPath)
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    try {
        $documentText = $strictUtf8.GetString($byteData)
    }
    catch {
        throw 'File is not valid UTF-8'
    }
    $rootNode = Parse-JsonDocument $documentText
    return [pscustomobject]@{
        Node = $rootNode
        Text = $documentText
    }
}

$exitCode = 1
try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one argument'
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) {
        throw 'Root path is empty'
    }
    if (-not [System.IO.Directory]::Exists($rootArgument)) {
        throw 'Root directory does not exist'
    }

    $rootFullPath = [System.IO.Path]::GetFullPath($rootArgument)
    $contextPath = [System.IO.Path]::Combine($rootFullPath, 'context.json')
    $contextDocument = Read-JsonDocument $contextPath

    if ($contextDocument.Node.Kind -cne 'object') {
        throw 'Context JSON root must be an object'
    }
    $contextProperties = $contextDocument.Node.Value
    if (-not $contextProperties.ContainsKey('profile')) {
        throw 'Missing profile key'
    }
    $profileNode = $contextProperties['profile']
    if ($profileNode.Kind -cne 'string') {
        throw 'Profile must be a string'
    }
    $profileValue = [string]$profileNode.Value

    if ($profileValue -ceq 'hold') {
        $exitCode = 0
    }
    elseif ($profileValue -ceq 'home' -or $profileValue -ceq 'away') {
        if ($profileValue -ceq 'home') {
            $desiredZone = 'local'
        }
        else {
            $desiredZone = 'edge'
        }

        $clientPath = [System.IO.Path]::Combine($rootFullPath, 'client.json')
        $clientDocument = Read-JsonDocument $clientPath

        if ($clientDocument.Node.Kind -cne 'object') {
            throw 'Client JSON root must be an object'
        }
        $clientProperties = $clientDocument.Node.Value
        if (-not $clientProperties.ContainsKey('network')) {
            throw 'Missing network key'
        }
        $networkNode = $clientProperties['network']
        if ($networkNode.Kind -cne 'object') {
            throw 'Network must be an object'
        }
        $networkProperties = $networkNode.Value
        if (-not $networkProperties.ContainsKey('zone')) {
            throw 'Missing zone key'
        }
        $zoneNode = $networkProperties['zone']
        if ($zoneNode.Kind -cne 'string') {
            throw 'Zone must be a string'
        }

        $existingZone = [string]$zoneNode.Value
        if ($existingZone -ceq $desiredZone) {
            $exitCode = 0
        }
        else {
            $clientText = $clientDocument.Text
            $prefix = $clientText.Substring(0, $zoneNode.Start)
            $suffix = $clientText.Substring($zoneNode.End)
            $newClientText = $prefix + '"' + $desiredZone + '"' + $suffix
            $utf8NoPreamble = [System.Text.UTF8Encoding]::new($false)
            $newClientBytes = $utf8NoPreamble.GetBytes($newClientText)
            [System.IO.File]::WriteAllBytes($clientPath, $newClientBytes)
            $exitCode = 0
        }
    }
    else {
        throw 'Unsupported profile value'
    }
}
catch {
    try {
        [Console]::Error.WriteLine('Error: ' + $_.Exception.Message)
    }
    catch {
    }
    $exitCode = 1
}

exit $exitCode
