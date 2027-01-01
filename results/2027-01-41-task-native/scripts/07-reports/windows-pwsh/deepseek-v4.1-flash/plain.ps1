$script:jpText = ''
$script:jpPos = 0
$script:jpLen = 0

function Skip-JsonWhitespace {
    while ($script:jpPos -lt $script:jpLen) {
        $charCode = [int]$script:jpText[$script:jpPos]
        if ($charCode -eq 32 -or $charCode -eq 9 -or $charCode -eq 10 -or $charCode -eq 13) {
            $script:jpPos += 1
        }
        else {
            break
        }
    }
}

function Get-JsonHexValue {
    param([string]$HexText)
    if ($HexText.Length -ne 4) {
        throw 'Invalid unicode escape'
    }
    $accum = 0
    for ($hexIndex = 0; $hexIndex -lt 4; $hexIndex += 1) {
        $hexCharCode = [int]$HexText[$hexIndex]
        if ($hexCharCode -ge 48 -and $hexCharCode -le 57) {
            $digitValue = $hexCharCode - 48
        }
        elseif ($hexCharCode -ge 65 -and $hexCharCode -le 70) {
            $digitValue = $hexCharCode - 55
        }
        elseif ($hexCharCode -ge 97 -and $hexCharCode -le 102) {
            $digitValue = $hexCharCode - 87
        }
        else {
            throw 'Invalid unicode escape digit'
        }
        $accum = ($accum * 16) + $digitValue
    }
    return $accum
}

function Read-JsonString {
    $script:jpPos += 1
    $builder = [System.Text.StringBuilder]::new()
    while ($script:jpPos -lt $script:jpLen) {
        $currentChar = $script:jpText[$script:jpPos]
        $currentCode = [int]$currentChar
        if ($currentCode -eq 34) {
            $script:jpPos += 1
            return $builder.ToString()
        }
        if ($currentCode -eq 92) {
            $script:jpPos += 1
            if ($script:jpPos -ge $script:jpLen) {
                throw 'Unterminated string escape'
            }
            $escapeCode = [int]$script:jpText[$script:jpPos]
            if ($escapeCode -eq 34) {
                [void]$builder.Append([char]34)
                $script:jpPos += 1
            }
            elseif ($escapeCode -eq 92) {
                [void]$builder.Append([char]92)
                $script:jpPos += 1
            }
            elseif ($escapeCode -eq 47) {
                [void]$builder.Append([char]47)
                $script:jpPos += 1
            }
            elseif ($escapeCode -eq 98) {
                [void]$builder.Append([char]8)
                $script:jpPos += 1
            }
            elseif ($escapeCode -eq 102) {
                [void]$builder.Append([char]12)
                $script:jpPos += 1
            }
            elseif ($escapeCode -eq 110) {
                [void]$builder.Append([char]10)
                $script:jpPos += 1
            }
            elseif ($escapeCode -eq 114) {
                [void]$builder.Append([char]13)
                $script:jpPos += 1
            }
            elseif ($escapeCode -eq 116) {
                [void]$builder.Append([char]9)
                $script:jpPos += 1
            }
            elseif ($escapeCode -eq 117) {
                $script:jpPos += 1
                if ($script:jpPos + 4 -gt $script:jpLen) {
                    throw 'Incomplete unicode escape'
                }
                $hexText = $script:jpText.Substring($script:jpPos, 4)
                $codeValue = Get-JsonHexValue $hexText
                $script:jpPos += 4
                if ($codeValue -ge 55296 -and $codeValue -le 56319) {
                    if ($script:jpPos + 6 -gt $script:jpLen) {
                        throw 'Unpaired high surrogate'
                    }
                    if ([int]$script:jpText[$script:jpPos] -ne 92 -or [int]$script:jpText[$script:jpPos + 1] -ne 117) {
                        throw 'Unpaired high surrogate'
                    }
                    $lowHex = $script:jpText.Substring($script:jpPos + 2, 4)
                    $lowValue = Get-JsonHexValue $lowHex
                    if ($lowValue -lt 56320 -or $lowValue -gt 57343) {
                        throw 'Invalid low surrogate'
                    }
                    $script:jpPos += 6
                    [void]$builder.Append([char]$codeValue)
                    [void]$builder.Append([char]$lowValue)
                }
                elseif ($codeValue -ge 56320 -and $codeValue -le 57343) {
                    throw 'Unpaired low surrogate'
                }
                else {
                    [void]$builder.Append([char]$codeValue)
                }
            }
            else {
                throw 'Invalid string escape'
            }
            continue
        }
        if ($currentCode -lt 32) {
            throw 'Unescaped control character in string'
        }
        [void]$builder.Append([char]$currentChar)
        $script:jpPos += 1
    }
    throw 'Unterminated string'
}

function Read-JsonNumber {
    if ($script:jpPos -ge $script:jpLen) {
        throw 'Invalid number'
    }
    if ([int]$script:jpText[$script:jpPos] -eq 45) {
        $script:jpPos += 1
        if ($script:jpPos -ge $script:jpLen) {
            throw 'Invalid number'
        }
    }
    $firstCode = [int]$script:jpText[$script:jpPos]
    if ($firstCode -eq 48) {
        $script:jpPos += 1
        if ($script:jpPos -lt $script:jpLen) {
            $nextCode = [int]$script:jpText[$script:jpPos]
            if ($nextCode -ge 48 -and $nextCode -le 57) {
                throw 'Invalid leading zero in number'
            }
        }
    }
    elseif ($firstCode -ge 49 -and $firstCode -le 57) {
        $script:jpPos += 1
        while ($script:jpPos -lt $script:jpLen) {
            $digitCode = [int]$script:jpText[$script:jpPos]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $script:jpPos += 1
            }
            else {
                break
            }
        }
    }
    else {
        throw 'Invalid number'
    }
    if ($script:jpPos -lt $script:jpLen -and [int]$script:jpText[$script:jpPos] -eq 46) {
        $script:jpPos += 1
        if ($script:jpPos -ge $script:jpLen) {
            throw 'Invalid number fraction'
        }
        $fractionCode = [int]$script:jpText[$script:jpPos]
        if ($fractionCode -lt 48 -or $fractionCode -gt 57) {
            throw 'Invalid number fraction'
        }
        while ($script:jpPos -lt $script:jpLen) {
            $fractionDigit = [int]$script:jpText[$script:jpPos]
            if ($fractionDigit -ge 48 -and $fractionDigit -le 57) {
                $script:jpPos += 1
            }
            else {
                break
            }
        }
    }
    if ($script:jpPos -lt $script:jpLen) {
        $exponentCode = [int]$script:jpText[$script:jpPos]
        if ($exponentCode -eq 101 -or $exponentCode -eq 69) {
            $script:jpPos += 1
            if ($script:jpPos -lt $script:jpLen) {
                $signCode = [int]$script:jpText[$script:jpPos]
                if ($signCode -eq 43 -or $signCode -eq 45) {
                    $script:jpPos += 1
                }
            }
            if ($script:jpPos -ge $script:jpLen) {
                throw 'Invalid number exponent'
            }
            $exponentDigit = [int]$script:jpText[$script:jpPos]
            if ($exponentDigit -lt 48 -or $exponentDigit -gt 57) {
                throw 'Invalid number exponent'
            }
            while ($script:jpPos -lt $script:jpLen) {
                $expDigit = [int]$script:jpText[$script:jpPos]
                if ($expDigit -ge 48 -and $expDigit -le 57) {
                    $script:jpPos += 1
                }
                else {
                    break
                }
            }
        }
    }
}

function Read-JsonObject {
    $script:jpPos += 1
    $objectMap = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    Skip-JsonWhitespace
    if ($script:jpPos -ge $script:jpLen) {
        throw 'Unterminated object'
    }
    if ([int]$script:jpText[$script:jpPos] -eq 125) {
        $script:jpPos += 1
        return [pscustomobject]@{ Kind = 'object'; Value = $objectMap }
    }
    while ($true) {
        Skip-JsonWhitespace
        if ($script:jpPos -ge $script:jpLen) {
            throw 'Unterminated object'
        }
        if ([int]$script:jpText[$script:jpPos] -ne 34) {
            throw 'Expected object key'
        }
        $keyText = Read-JsonString
        Skip-JsonWhitespace
        if ($script:jpPos -ge $script:jpLen) {
            throw 'Unterminated object'
        }
        if ([int]$script:jpText[$script:jpPos] -ne 58) {
            throw 'Expected colon'
        }
        $script:jpPos += 1
        $valueNode = Read-JsonValue
        if ($objectMap.ContainsKey($keyText)) {
            throw 'Duplicate object key'
        }
        $objectMap.Add($keyText, $valueNode)
        Skip-JsonWhitespace
        if ($script:jpPos -ge $script:jpLen) {
            throw 'Unterminated object'
        }
        $separatorCode = [int]$script:jpText[$script:jpPos]
        if ($separatorCode -eq 44) {
            $script:jpPos += 1
        }
        elseif ($separatorCode -eq 125) {
            $script:jpPos += 1
            break
        }
        else {
            throw 'Expected comma or closing brace'
        }
    }
    return [pscustomobject]@{ Kind = 'object'; Value = $objectMap }
}

function Read-JsonArray {
    $script:jpPos += 1
    $itemList = [System.Collections.Generic.List[object]]::new()
    Skip-JsonWhitespace
    if ($script:jpPos -ge $script:jpLen) {
        throw 'Unterminated array'
    }
    if ([int]$script:jpText[$script:jpPos] -eq 93) {
        $script:jpPos += 1
        return [pscustomobject]@{ Kind = 'array'; Value = $itemList }
    }
    while ($true) {
        $valueNode = Read-JsonValue
        $itemList.Add($valueNode)
        Skip-JsonWhitespace
        if ($script:jpPos -ge $script:jpLen) {
            throw 'Unterminated array'
        }
        $separatorCode = [int]$script:jpText[$script:jpPos]
        if ($separatorCode -eq 44) {
            $script:jpPos += 1
        }
        elseif ($separatorCode -eq 93) {
            $script:jpPos += 1
            break
        }
        else {
            throw 'Expected comma or closing bracket'
        }
    }
    return [pscustomobject]@{ Kind = 'array'; Value = $itemList }
}

function Read-JsonValue {
    Skip-JsonWhitespace
    if ($script:jpPos -ge $script:jpLen) {
        throw 'Unexpected end of JSON'
    }
    $valueCode = [int]$script:jpText[$script:jpPos]
    if ($valueCode -eq 123) {
        return (Read-JsonObject)
    }
    if ($valueCode -eq 91) {
        return (Read-JsonArray)
    }
    if ($valueCode -eq 34) {
        $stringValue = Read-JsonString
        return [pscustomobject]@{ Kind = 'string'; Value = $stringValue }
    }
    if ($valueCode -eq 116) {
        if ($script:jpPos + 4 -gt $script:jpLen) {
            throw 'Invalid literal'
        }
        $literalText = $script:jpText.Substring($script:jpPos, 4)
        if (-not [string]::Equals($literalText, 'true', [System.StringComparison]::Ordinal)) {
            throw 'Invalid literal'
        }
        $script:jpPos += 4
        return [pscustomobject]@{ Kind = 'bool'; Value = $true }
    }
    if ($valueCode -eq 102) {
        if ($script:jpPos + 5 -gt $script:jpLen) {
            throw 'Invalid literal'
        }
        $literalText = $script:jpText.Substring($script:jpPos, 5)
        if (-not [string]::Equals($literalText, 'false', [System.StringComparison]::Ordinal)) {
            throw 'Invalid literal'
        }
        $script:jpPos += 5
        return [pscustomobject]@{ Kind = 'bool'; Value = $false }
    }
    if ($valueCode -eq 110) {
        if ($script:jpPos + 4 -gt $script:jpLen) {
            throw 'Invalid literal'
        }
        $literalText = $script:jpText.Substring($script:jpPos, 4)
        if (-not [string]::Equals($literalText, 'null', [System.StringComparison]::Ordinal)) {
            throw 'Invalid literal'
        }
        $script:jpPos += 4
        return [pscustomobject]@{ Kind = 'null'; Value = $null }
    }
    if ($valueCode -eq 45 -or ($valueCode -ge 48 -and $valueCode -le 57)) {
        Read-JsonNumber
        return [pscustomobject]@{ Kind = 'number'; Value = $null }
    }
    throw 'Invalid JSON value'
}

function Parse-JsonDocument {
    $documentNode = Read-JsonValue
    Skip-JsonWhitespace
    if ($script:jpPos -ne $script:jpLen) {
        throw 'Trailing content after JSON value'
    }
    return $documentNode
}

function ConvertTo-JsonStringLiteral {
    param([string]$StringValue)
    $builder = [System.Text.StringBuilder]::new()
    [void]$builder.Append('"')
    for ($stringIndex = 0; $stringIndex -lt $StringValue.Length; $stringIndex += 1) {
        $currentChar = $StringValue[$stringIndex]
        $currentCode = [int]$currentChar
        if ($currentCode -eq 34) {
            [void]$builder.Append('\"')
        }
        elseif ($currentCode -eq 92) {
            [void]$builder.Append('\\')
        }
        elseif ($currentCode -eq 8) {
            [void]$builder.Append('\b')
        }
        elseif ($currentCode -eq 12) {
            [void]$builder.Append('\f')
        }
        elseif ($currentCode -eq 10) {
            [void]$builder.Append('\n')
        }
        elseif ($currentCode -eq 13) {
            [void]$builder.Append('\r')
        }
        elseif ($currentCode -eq 9) {
            [void]$builder.Append('\t')
        }
        elseif ($currentCode -lt 32) {
            [void]$builder.Append('\u' + $currentCode.ToString('x4'))
        }
        else {
            [void]$builder.Append([char]$currentChar)
        }
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}

try {
    if ($args.Count -lt 1) {
        throw 'Missing ROOT argument'
    }
    $rootArgument = [string]$args[0]
    if ($rootArgument.Length -eq 0) {
        throw 'Empty ROOT argument'
    }
    $rootFullPath = [System.IO.Path]::GetFullPath($rootArgument)
    $inputDirectoryPath = [System.IO.Path]::Combine($rootFullPath, 'in')
    if (-not [System.IO.Directory]::Exists($inputDirectoryPath)) {
        throw 'Input directory is missing'
    }
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $resultIds = [System.Collections.Generic.List[string]]::new()
    $entryPaths = [System.IO.Directory]::GetFileSystemEntries($inputDirectoryPath)
    foreach ($entryPath in $entryPaths) {
        $entryName = [System.IO.Path]::GetFileName($entryPath)
        if (-not $entryName.EndsWith('.json', [System.StringComparison]::Ordinal)) {
            continue
        }
        $entryAttributes = [System.IO.File]::GetAttributes($entryPath)
        if (($entryAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
            continue
        }
        if (($entryAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'Input report is not a regular file'
        }
        $reportBytes = [System.IO.File]::ReadAllBytes($entryPath)
        $reportText = $strictUtf8.GetString($reportBytes)
        if ($reportText.Length -gt 0 -and [int]$reportText[0] -eq 65279) {
            $reportText = $reportText.Substring(1)
        }
        $script:jpText = $reportText
        $script:jpPos = 0
        $script:jpLen = $reportText.Length
        $documentNode = Parse-JsonDocument
        if ($documentNode.Kind -cne 'object') {
            throw 'Report must be a JSON object'
        }
        $reportMap = $documentNode.Value
        if (-not $reportMap.ContainsKey('id')) {
            throw 'Report is missing id'
        }
        if (-not $reportMap.ContainsKey('ok')) {
            throw 'Report is missing ok'
        }
        $idNode = $reportMap['id']
        $okNode = $reportMap['ok']
        if ($idNode.Kind -cne 'string') {
            throw 'Report id must be a string'
        }
        if ($okNode.Kind -cne 'bool') {
            throw 'Report ok must be a boolean'
        }
        $idText = [string]$idNode.Value
        if ($idText.Length -eq 0) {
            throw 'Report id must be nonempty'
        }
        if ($okNode.Value -eq $true) {
            $resultIds.Add($idText)
        }
    }
    $resultIds.Sort([System.StringComparer]::Ordinal)
    $outputBuilder = [System.Text.StringBuilder]::new()
    [void]$outputBuilder.Append('[')
    for ($resultIndex = 0; $resultIndex -lt $resultIds.Count; $resultIndex += 1) {
        if ($resultIndex -gt 0) {
            [void]$outputBuilder.Append(',')
        }
        [void]$outputBuilder.Append((ConvertTo-JsonStringLiteral -StringValue $resultIds[$resultIndex]))
    }
    [void]$outputBuilder.Append(']')
    $resultPath = [System.IO.Path]::Combine($rootFullPath, 'result.json')
    $resultBytes = $strictUtf8.GetBytes($outputBuilder.ToString())
    [System.IO.File]::WriteAllBytes($resultPath, $resultBytes)
    exit 0
}
catch {
    try {
        [Console]::Error.WriteLine('Error: ' + $_.Exception.Message)
    }
    catch {
    }
    exit 1
}
