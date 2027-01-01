$ErrorActionPreference = 'Stop'

function Skip-JsonWhitespace {
    while ($script:JsonPosition -lt $script:JsonText.Length) {
        $currentCharacter = $script:JsonText[$script:JsonPosition]
        if ($currentCharacter -eq [char]0x20 -or $currentCharacter -eq [char]0x09 -or $currentCharacter -eq [char]0x0A -or $currentCharacter -eq [char]0x0D) {
            $script:JsonPosition++
        }
        else {
            break
        }
    }
}

function Read-JsonStringToken {
    if ($script:JsonPosition -ge $script:JsonText.Length -or $script:JsonText[$script:JsonPosition] -ne [char]0x22) {
        throw 'Expected JSON string.'
    }

    $stringStart = $script:JsonPosition
    $script:JsonPosition++
    $stringBuilder = New-Object System.Text.StringBuilder

    while ($script:JsonPosition -lt $script:JsonText.Length) {
        $currentCharacter = $script:JsonText[$script:JsonPosition]
        $script:JsonPosition++

        if ($currentCharacter -eq [char]0x22) {
            return [pscustomobject]@{
                Value = $stringBuilder.ToString()
                Start = $stringStart
                End = $script:JsonPosition
            }
        }

        if ([int]$currentCharacter -lt 0x20) {
            throw 'Invalid control character in JSON string.'
        }

        if ($currentCharacter -ne [char]0x5C) {
            [void]$stringBuilder.Append($currentCharacter)
            continue
        }

        if ($script:JsonPosition -ge $script:JsonText.Length) {
            throw 'Incomplete JSON escape.'
        }

        $escapeCharacter = $script:JsonText[$script:JsonPosition]
        $script:JsonPosition++
        switch ([int]$escapeCharacter) {
            0x22 { [void]$stringBuilder.Append([char]0x22) }
            0x5C { [void]$stringBuilder.Append([char]0x5C) }
            0x2F { [void]$stringBuilder.Append([char]0x2F) }
            0x62 { [void]$stringBuilder.Append([char]0x08) }
            0x66 { [void]$stringBuilder.Append([char]0x0C) }
            0x6E { [void]$stringBuilder.Append([char]0x0A) }
            0x72 { [void]$stringBuilder.Append([char]0x0D) }
            0x74 { [void]$stringBuilder.Append([char]0x09) }
            0x75 {
                if ($script:JsonPosition + 4 -gt $script:JsonText.Length) {
                    throw 'Incomplete Unicode escape.'
                }
                $hexText = $script:JsonText.Substring($script:JsonPosition, 4)
                $unicodeCodeUnit = 0
                $parsedHex = [int]::TryParse($hexText, [System.Globalization.NumberStyles]::HexNumber, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$unicodeCodeUnit)
                if (-not $parsedHex) {
                    throw 'Invalid Unicode escape.'
                }
                [void]$stringBuilder.Append([char]$unicodeCodeUnit)
                $script:JsonPosition += 4
            }
            default { throw 'Invalid JSON escape.' }
        }
    }

    throw 'Unterminated JSON string.'
}

function New-JsonNode {
    param($NodeKind, $NodeValue, $NodeStart, $NodeEnd, $NodeProperties)
    return [pscustomobject]@{
        Kind = $NodeKind
        Value = $NodeValue
        Start = $NodeStart
        End = $NodeEnd
        Properties = $NodeProperties
    }
}

function Parse-JsonValue {
    Skip-JsonWhitespace
    if ($script:JsonPosition -ge $script:JsonText.Length) {
        throw 'Expected JSON value.'
    }

    $valueStart = $script:JsonPosition
    $currentCharacter = $script:JsonText[$script:JsonPosition]

    if ($currentCharacter -eq [char]0x22) {
        $stringToken = Read-JsonStringToken
        return (New-JsonNode 'string' $stringToken.Value $stringToken.Start $stringToken.End $null)
    }

    if ($currentCharacter -eq [char]0x7B) {
        $script:JsonPosition++
        $properties = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
        Skip-JsonWhitespace
        if ($script:JsonPosition -lt $script:JsonText.Length -and $script:JsonText[$script:JsonPosition] -eq [char]0x7D) {
            $script:JsonPosition++
            return (New-JsonNode 'object' $null $valueStart $script:JsonPosition $properties)
        }

        while ($true) {
            Skip-JsonWhitespace
            $propertyToken = Read-JsonStringToken
            Skip-JsonWhitespace
            if ($script:JsonPosition -ge $script:JsonText.Length -or $script:JsonText[$script:JsonPosition] -ne [char]0x3A) {
                throw 'Expected colon after JSON object key.'
            }
            $script:JsonPosition++
            $propertyValue = Parse-JsonValue
            if ($properties.ContainsKey($propertyToken.Value)) {
                throw 'Duplicate JSON object key.'
            }
            $properties.Add($propertyToken.Value, $propertyValue)
            Skip-JsonWhitespace
            if ($script:JsonPosition -ge $script:JsonText.Length) {
                throw 'Unterminated JSON object.'
            }
            if ($script:JsonText[$script:JsonPosition] -eq [char]0x7D) {
                $script:JsonPosition++
                break
            }
            if ($script:JsonText[$script:JsonPosition] -ne [char]0x2C) {
                throw 'Expected comma in JSON object.'
            }
            $script:JsonPosition++
        }
        return (New-JsonNode 'object' $null $valueStart $script:JsonPosition $properties)
    }

    if ($currentCharacter -eq [char]0x5B) {
        $script:JsonPosition++
        Skip-JsonWhitespace
        if ($script:JsonPosition -lt $script:JsonText.Length -and $script:JsonText[$script:JsonPosition] -eq [char]0x5D) {
            $script:JsonPosition++
            return (New-JsonNode 'array' $null $valueStart $script:JsonPosition $null)
        }
        while ($true) {
            $null = Parse-JsonValue
            Skip-JsonWhitespace
            if ($script:JsonPosition -ge $script:JsonText.Length) {
                throw 'Unterminated JSON array.'
            }
            if ($script:JsonText[$script:JsonPosition] -eq [char]0x5D) {
                $script:JsonPosition++
                break
            }
            if ($script:JsonText[$script:JsonPosition] -ne [char]0x2C) {
                throw 'Expected comma in JSON array.'
            }
            $script:JsonPosition++
        }
        return (New-JsonNode 'array' $null $valueStart $script:JsonPosition $null)
    }

    if ($currentCharacter -eq [char]0x74 -and $script:JsonText.Substring($script:JsonPosition).StartsWith('true', [System.StringComparison]::Ordinal)) {
        $script:JsonPosition += 4
        return (New-JsonNode 'boolean' $true $valueStart $script:JsonPosition $null)
    }
    if ($currentCharacter -eq [char]0x66 -and $script:JsonText.Substring($script:JsonPosition).StartsWith('false', [System.StringComparison]::Ordinal)) {
        $script:JsonPosition += 5
        return (New-JsonNode 'boolean' $false $valueStart $script:JsonPosition $null)
    }
    if ($currentCharacter -eq [char]0x6E -and $script:JsonText.Substring($script:JsonPosition).StartsWith('null', [System.StringComparison]::Ordinal)) {
        $script:JsonPosition += 4
        return (New-JsonNode 'null' $null $valueStart $script:JsonPosition $null)
    }

    $remainingJson = $script:JsonText.Substring($script:JsonPosition)
    $numberMatch = [System.Text.RegularExpressions.Regex]::Match($remainingJson, '\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')
    if ($numberMatch.Success) {
        $script:JsonPosition += $numberMatch.Length
        return (New-JsonNode 'number' $null $valueStart $script:JsonPosition $null)
    }

    throw 'Invalid JSON value.'
}

function Read-JsonDocument {
    param([string]$FilePath)

    $fileBytes = [System.IO.File]::ReadAllBytes($FilePath)
    $bomLength = 0
    if ($fileBytes.Length -ge 3 -and $fileBytes[0] -eq 0xEF -and $fileBytes[1] -eq 0xBB -and $fileBytes[2] -eq 0xBF) {
        $bomLength = 3
    }
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $jsonText = $strictUtf8.GetString($fileBytes, $bomLength, $fileBytes.Length - $bomLength)

    $script:JsonText = $jsonText
    $script:JsonPosition = 0
    $rootNode = Parse-JsonValue
    Skip-JsonWhitespace
    if ($script:JsonPosition -ne $script:JsonText.Length) {
        throw 'Unexpected data after JSON value.'
    }

    return [pscustomobject]@{
        Bytes = $fileBytes
        BomLength = $bomLength
        Text = $jsonText
        Root = $rootNode
    }
}

function Get-RequiredProperty {
    param($ObjectNode, [string]$PropertyName)
    if ($null -eq $ObjectNode -or $ObjectNode.Kind -ne 'object' -or -not $ObjectNode.Properties.ContainsKey($PropertyName)) {
        throw 'Missing required JSON property.'
    }
    return $ObjectNode.Properties[$PropertyName]
}

function Get-UpgradedBytes {
    param($Document, $ModeNode)
    $byteStart = $Document.BomLength + [System.Text.Encoding]::UTF8.GetByteCount($Document.Text.Substring(0, $ModeNode.Start))
    $byteEnd = $Document.BomLength + [System.Text.Encoding]::UTF8.GetByteCount($Document.Text.Substring(0, $ModeNode.End))
    $replacementBytes = [System.Text.Encoding]::ASCII.GetBytes('"modern"')
    $suffixLength = $Document.Bytes.Length - $byteEnd
    $updatedBytes = New-Object byte[] ($byteStart + $replacementBytes.Length + $suffixLength)
    [System.Array]::Copy($Document.Bytes, 0, $updatedBytes, 0, $byteStart)
    [System.Array]::Copy($replacementBytes, 0, $updatedBytes, $byteStart, $replacementBytes.Length)
    [System.Array]::Copy($Document.Bytes, $byteEnd, $updatedBytes, $byteStart + $replacementBytes.Length, $suffixLength)
    return ,$updatedBytes
}

try {
    if ($args.Count -lt 1) {
        throw 'ROOT argument is required.'
    }

    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT directory does not exist.'
    }

    $releasePath = [System.IO.Path]::Combine($rootPath, 'release.json')
    $releaseDocument = Read-JsonDocument $releasePath
    $authorizedNode = Get-RequiredProperty $releaseDocument.Root 'authorized'
    if ($authorizedNode.Kind -ne 'boolean') {
        throw 'authorized must be a JSON boolean.'
    }
    if (-not $authorizedNode.Value) {
        exit 0
    }

    $serviceNames = @('app.json', 'worker.json')
    $serviceDocuments = @()
    $serviceModes = @()

    foreach ($serviceName in $serviceNames) {
        $servicePath = [System.IO.Path]::Combine($rootPath, $serviceName)
        $serviceDocument = Read-JsonDocument $servicePath
        if ($serviceDocument.Root.Kind -ne 'object') {
            throw 'Service JSON must be an object.'
        }
        $modeNode = Get-RequiredProperty $serviceDocument.Root 'mode'
        if ($modeNode.Kind -ne 'string' -or ($modeNode.Value -cne 'legacy' -and $modeNode.Value -cne 'modern')) {
            throw 'Service mode must be legacy or modern.'
        }
        if ($modeNode.Value -ceq 'legacy') {
            $readyNode = Get-RequiredProperty $serviceDocument.Root 'ready'
            if ($readyNode.Kind -ne 'boolean' -or -not $readyNode.Value) {
                throw 'A legacy service must be ready.'
            }
        }
        $serviceDocuments += ,$serviceDocument
        $serviceModes += ,$modeNode
    }

    $plannedBytes = @($null, $null)
    for ($serviceIndex = 0; $serviceIndex -lt 2; $serviceIndex++) {
        if ($serviceModes[$serviceIndex].Value -ceq 'legacy') {
            $plannedBytes[$serviceIndex] = Get-UpgradedBytes $serviceDocuments[$serviceIndex] $serviceModes[$serviceIndex]
        }
    }

    for ($serviceIndex = 0; $serviceIndex -lt 2; $serviceIndex++) {
        if ($null -ne $plannedBytes[$serviceIndex]) {
            $servicePath = [System.IO.Path]::Combine($rootPath, $serviceNames[$serviceIndex])
            [System.IO.File]::WriteAllBytes($servicePath, $plannedBytes[$serviceIndex])
        }
    }

    exit 0
}
catch {
    [System.Console]::Error.WriteLine('Invalid input or I/O error.')
    exit 1
}
