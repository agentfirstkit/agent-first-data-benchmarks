$ErrorActionPreference = 'Stop'

$script:JsonText = ''
$script:JsonLength = 0
$script:JsonPos = 0
$script:JsonDepth = 0
$script:JsonNumberValue = New-Object System.Object

function Skip-JsonWhitespace {
    while ($script:JsonPos -lt $script:JsonLength) {
        $charCode = [int]$script:JsonText[$script:JsonPos]
        if ($charCode -eq 32 -or $charCode -eq 9 -or $charCode -eq 10 -or $charCode -eq 13) {
            $script:JsonPos = $script:JsonPos + 1
        } else {
            break
        }
    }
}

function Read-JsonHex4 {
    if (($script:JsonPos + 4) -gt $script:JsonLength) {
        throw 'Truncated Unicode escape.'
    }
    $hexText = $script:JsonText.Substring($script:JsonPos, 4)
    for ($hexIndex = 0; $hexIndex -lt 4; $hexIndex = $hexIndex + 1) {
        if (-not [System.Uri]::IsHexDigit($hexText[$hexIndex])) {
            throw 'Invalid Unicode escape.'
        }
    }
    $hexValue = [System.Convert]::ToInt32($hexText, 16)
    $script:JsonPos = $script:JsonPos + 4
    return $hexValue
}

function Read-JsonString {
    if ($script:JsonPos -ge $script:JsonLength -or [int]$script:JsonText[$script:JsonPos] -ne 34) {
        throw 'Expected JSON string.'
    }
    $script:JsonPos = $script:JsonPos + 1
    $builder = New-Object System.Text.StringBuilder
    while ($script:JsonPos -lt $script:JsonLength) {
        $currentChar = $script:JsonText[$script:JsonPos]
        $charCode = [int]$currentChar
        if ($charCode -eq 34) {
            $script:JsonPos = $script:JsonPos + 1
            return $builder.ToString()
        }
        if ($charCode -lt 32) {
            throw 'Unescaped control character in JSON string.'
        }
        if ($charCode -eq 92) {
            $script:JsonPos = $script:JsonPos + 1
            if ($script:JsonPos -ge $script:JsonLength) {
                throw 'Truncated JSON escape.'
            }
            $escapeCode = [int]$script:JsonText[$script:JsonPos]
            $script:JsonPos = $script:JsonPos + 1
            if ($escapeCode -eq 34) {
                $null = $builder.Append([char]34)
            } elseif ($escapeCode -eq 92) {
                $null = $builder.Append([char]92)
            } elseif ($escapeCode -eq 47) {
                $null = $builder.Append([char]47)
            } elseif ($escapeCode -eq 98) {
                $null = $builder.Append([char]8)
            } elseif ($escapeCode -eq 102) {
                $null = $builder.Append([char]12)
            } elseif ($escapeCode -eq 110) {
                $null = $builder.Append([char]10)
            } elseif ($escapeCode -eq 114) {
                $null = $builder.Append([char]13)
            } elseif ($escapeCode -eq 116) {
                $null = $builder.Append([char]9)
            } elseif ($escapeCode -eq 117) {
                $codeUnit = Read-JsonHex4
                if ($codeUnit -ge 55296 -and $codeUnit -le 56319) {
                    if (($script:JsonPos + 1) -ge $script:JsonLength) {
                        throw 'Unpaired high surrogate.'
                    }
                    if ([int]$script:JsonText[$script:JsonPos] -ne 92 -or [int]$script:JsonText[$script:JsonPos + 1] -ne 117) {
                        throw 'Unpaired high surrogate.'
                    }
                    $script:JsonPos = $script:JsonPos + 2
                    $lowUnit = Read-JsonHex4
                    if ($lowUnit -lt 56320 -or $lowUnit -gt 57343) {
                        throw 'Invalid low surrogate.'
                    }
                    $null = $builder.Append([char]$codeUnit)
                    $null = $builder.Append([char]$lowUnit)
                } elseif ($codeUnit -ge 56320 -and $codeUnit -le 57343) {
                    throw 'Unpaired low surrogate.'
                } else {
                    $null = $builder.Append([char]$codeUnit)
                }
            } else {
                throw 'Invalid JSON escape.'
            }
        } else {
            $null = $builder.Append($currentChar)
            $script:JsonPos = $script:JsonPos + 1
        }
    }
    throw 'Unterminated JSON string.'
}

function Read-JsonNumber {
    if ([int]$script:JsonText[$script:JsonPos] -eq 45) {
        $script:JsonPos = $script:JsonPos + 1
        if ($script:JsonPos -ge $script:JsonLength) {
            throw 'Invalid JSON number.'
        }
    }
    $firstDigitCode = [int]$script:JsonText[$script:JsonPos]
    if ($firstDigitCode -eq 48) {
        $script:JsonPos = $script:JsonPos + 1
        if ($script:JsonPos -lt $script:JsonLength) {
            $afterZeroCode = [int]$script:JsonText[$script:JsonPos]
            if ($afterZeroCode -ge 48 -and $afterZeroCode -le 57) {
                throw 'Invalid leading zero in JSON number.'
            }
        }
    } elseif ($firstDigitCode -ge 49 -and $firstDigitCode -le 57) {
        $script:JsonPos = $script:JsonPos + 1
        while ($script:JsonPos -lt $script:JsonLength) {
            $nextCode = [int]$script:JsonText[$script:JsonPos]
            if ($nextCode -ge 48 -and $nextCode -le 57) {
                $script:JsonPos = $script:JsonPos + 1
            } else {
                break
            }
        }
    } else {
        throw 'Invalid JSON number.'
    }
    if ($script:JsonPos -lt $script:JsonLength -and [int]$script:JsonText[$script:JsonPos] -eq 46) {
        $script:JsonPos = $script:JsonPos + 1
        if ($script:JsonPos -ge $script:JsonLength) {
            throw 'Invalid JSON fraction.'
        }
        $fractionCode = [int]$script:JsonText[$script:JsonPos]
        if ($fractionCode -lt 48 -or $fractionCode -gt 57) {
            throw 'Invalid JSON fraction.'
        }
        while ($script:JsonPos -lt $script:JsonLength) {
            $nextCode = [int]$script:JsonText[$script:JsonPos]
            if ($nextCode -ge 48 -and $nextCode -le 57) {
                $script:JsonPos = $script:JsonPos + 1
            } else {
                break
            }
        }
    }
    if ($script:JsonPos -lt $script:JsonLength) {
        $exponentCode = [int]$script:JsonText[$script:JsonPos]
        if ($exponentCode -eq 101 -or $exponentCode -eq 69) {
            $script:JsonPos = $script:JsonPos + 1
            if ($script:JsonPos -lt $script:JsonLength) {
                $signCode = [int]$script:JsonText[$script:JsonPos]
                if ($signCode -eq 43 -or $signCode -eq 45) {
                    $script:JsonPos = $script:JsonPos + 1
                }
            }
            if ($script:JsonPos -ge $script:JsonLength) {
                throw 'Invalid JSON exponent.'
            }
            $exponentDigitCode = [int]$script:JsonText[$script:JsonPos]
            if ($exponentDigitCode -lt 48 -or $exponentDigitCode -gt 57) {
                throw 'Invalid JSON exponent.'
            }
            while ($script:JsonPos -lt $script:JsonLength) {
                $nextCode = [int]$script:JsonText[$script:JsonPos]
                if ($nextCode -ge 48 -and $nextCode -le 57) {
                    $script:JsonPos = $script:JsonPos + 1
                } else {
                    break
                }
            }
        }
    }
    return $script:JsonNumberValue
}

function Read-JsonObject {
    $script:JsonPos = $script:JsonPos + 1
    $map = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    Skip-JsonWhitespace
    if ($script:JsonPos -lt $script:JsonLength -and [int]$script:JsonText[$script:JsonPos] -eq 125) {
        $script:JsonPos = $script:JsonPos + 1
        Write-Output -NoEnumerate $map
        return
    }
    while ($true) {
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength -or [int]$script:JsonText[$script:JsonPos] -ne 34) {
            throw 'Expected JSON object key.'
        }
        $keyText = Read-JsonString
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength -or [int]$script:JsonText[$script:JsonPos] -ne 58) {
            throw 'Expected JSON name separator.'
        }
        $script:JsonPos = $script:JsonPos + 1
        $itemValue = Read-JsonValue
        if ($map.ContainsKey($keyText)) {
            throw 'Duplicate JSON object key.'
        }
        $map.Add($keyText, $itemValue)
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength) {
            throw 'Unterminated JSON object.'
        }
        $separatorCode = [int]$script:JsonText[$script:JsonPos]
        if ($separatorCode -eq 44) {
            $script:JsonPos = $script:JsonPos + 1
        } elseif ($separatorCode -eq 125) {
            $script:JsonPos = $script:JsonPos + 1
            break
        } else {
            throw 'Expected JSON object separator.'
        }
    }
    Write-Output -NoEnumerate $map
}

function Read-JsonArray {
    $script:JsonPos = $script:JsonPos + 1
    $list = New-Object 'System.Collections.Generic.List[object]'
    Skip-JsonWhitespace
    if ($script:JsonPos -lt $script:JsonLength -and [int]$script:JsonText[$script:JsonPos] -eq 93) {
        $script:JsonPos = $script:JsonPos + 1
        Write-Output -NoEnumerate $list
        return
    }
    while ($true) {
        $itemValue = Read-JsonValue
        $list.Add($itemValue)
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength) {
            throw 'Unterminated JSON array.'
        }
        $separatorCode = [int]$script:JsonText[$script:JsonPos]
        if ($separatorCode -eq 44) {
            $script:JsonPos = $script:JsonPos + 1
        } elseif ($separatorCode -eq 93) {
            $script:JsonPos = $script:JsonPos + 1
            break
        } else {
            throw 'Expected JSON array separator.'
        }
    }
    Write-Output -NoEnumerate $list
}

function Read-JsonValue {
    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonLength) {
        throw 'Truncated JSON value.'
    }
    $valueCode = [int]$script:JsonText[$script:JsonPos]
    if ($valueCode -eq 123) {
        if ($script:JsonDepth -ge 256) {
            throw 'JSON nesting too deep.'
        }
        $script:JsonDepth = $script:JsonDepth + 1
        $parsedValue = Read-JsonObject
        $script:JsonDepth = $script:JsonDepth - 1
        Write-Output -NoEnumerate $parsedValue
        return
    }
    if ($valueCode -eq 91) {
        if ($script:JsonDepth -ge 256) {
            throw 'JSON nesting too deep.'
        }
        $script:JsonDepth = $script:JsonDepth + 1
        $parsedValue = Read-JsonArray
        $script:JsonDepth = $script:JsonDepth - 1
        Write-Output -NoEnumerate $parsedValue
        return
    }
    if ($valueCode -eq 34) {
        $parsedString = Read-JsonString
        Write-Output -NoEnumerate $parsedString
        return
    }
    if ($valueCode -eq 116) {
        if (($script:JsonPos + 4) -gt $script:JsonLength -or $script:JsonText.Substring($script:JsonPos, 4) -cne 'true') {
            throw 'Invalid JSON literal.'
        }
        $script:JsonPos = $script:JsonPos + 4
        return $true
    }
    if ($valueCode -eq 102) {
        if (($script:JsonPos + 5) -gt $script:JsonLength -or $script:JsonText.Substring($script:JsonPos, 5) -cne 'false') {
            throw 'Invalid JSON literal.'
        }
        $script:JsonPos = $script:JsonPos + 5
        return $false
    }
    if ($valueCode -eq 110) {
        if (($script:JsonPos + 4) -gt $script:JsonLength -or $script:JsonText.Substring($script:JsonPos, 4) -cne 'null') {
            throw 'Invalid JSON literal.'
        }
        $script:JsonPos = $script:JsonPos + 4
        return $null
    }
    if ($valueCode -eq 45 -or ($valueCode -ge 48 -and $valueCode -le 57)) {
        return Read-JsonNumber
    }
    throw 'Invalid JSON value.'
}

function ConvertFrom-JsonLine {
    param([string]$LineText)
    $script:JsonText = $LineText
    $script:JsonLength = $LineText.Length
    $script:JsonPos = 0
    $script:JsonDepth = 0
    $parsed = Read-JsonValue
    Skip-JsonWhitespace
    if ($script:JsonPos -ne $script:JsonLength) {
        throw 'Trailing characters on JSON line.'
    }
    Write-Output -NoEnumerate $parsed
}

function Get-CodepointSortKey {
    param([string]$Text)
    $sortBuilder = New-Object System.Text.StringBuilder
    $textIndex = 0
    while ($textIndex -lt $Text.Length) {
        $unitValue = [int]$Text[$textIndex]
        if ($unitValue -ge 55296 -and $unitValue -le 56319) {
            if (($textIndex + 1) -ge $Text.Length) {
                throw 'Invalid Unicode scalar value.'
            }
            $lowValue = [int]$Text[$textIndex + 1]
            if ($lowValue -lt 56320 -or $lowValue -gt 57343) {
                throw 'Invalid Unicode scalar value.'
            }
            $scalarValue = 65536 + (($unitValue - 55296) * 1024) + ($lowValue - 56320)
            $textIndex = $textIndex + 2
        } elseif ($unitValue -ge 56320 -and $unitValue -le 57343) {
            throw 'Invalid Unicode scalar value.'
        } else {
            $scalarValue = $unitValue
            $textIndex = $textIndex + 1
        }
        $null = $sortBuilder.Append($scalarValue.ToString('X6', [System.Globalization.CultureInfo]::InvariantCulture))
    }
    return $sortBuilder.ToString()
}

function ConvertTo-JsonString {
    param([string]$Text)
    $jsonBuilder = New-Object System.Text.StringBuilder
    $null = $jsonBuilder.Append('"')
    for ($textIndex = 0; $textIndex -lt $Text.Length; $textIndex = $textIndex + 1) {
        $charCode = [int]$Text[$textIndex]
        if ($charCode -eq 34) {
            $null = $jsonBuilder.Append('\"')
        } elseif ($charCode -eq 92) {
            $null = $jsonBuilder.Append('\\')
        } elseif ($charCode -eq 8) {
            $null = $jsonBuilder.Append('\b')
        } elseif ($charCode -eq 12) {
            $null = $jsonBuilder.Append('\f')
        } elseif ($charCode -eq 10) {
            $null = $jsonBuilder.Append('\n')
        } elseif ($charCode -eq 13) {
            $null = $jsonBuilder.Append('\r')
        } elseif ($charCode -eq 9) {
            $null = $jsonBuilder.Append('\t')
        } elseif ($charCode -lt 32) {
            $null = $jsonBuilder.Append('\u')
            $null = $jsonBuilder.Append($charCode.ToString('X4', [System.Globalization.CultureInfo]::InvariantCulture))
        } else {
            $null = $jsonBuilder.Append($Text[$textIndex])
        }
    }
    $null = $jsonBuilder.Append('"')
    return $jsonBuilder.ToString()
}

$tempPath = $null
$exitCode = 0
$failureText = ''

try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one ROOT argument.'
    }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) {
        throw 'ROOT argument is empty.'
    }
    try {
        $resolvedRoot = Resolve-Path -LiteralPath $rootArgument -ErrorAction Stop
        $rootPath = $resolvedRoot.ProviderPath
    } catch {
        throw 'Invalid ROOT path.'
    }
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT is not a directory.'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0 -or ($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT is not a regular directory.'
    }
    $feedPath = [System.IO.Path]::Combine($rootPath, 'feed.jsonl')
    $namesPath = [System.IO.Path]::Combine($rootPath, 'names.json')
    if (-not [System.IO.File]::Exists($feedPath)) {
        throw 'feed.jsonl is missing.'
    }
    $feedAttributes = [System.IO.File]::GetAttributes($feedPath)
    if (($feedAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or ($feedAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'feed.jsonl is not a regular file.'
    }
    if ([System.IO.Directory]::Exists($namesPath)) {
        throw 'names.json is a directory.'
    }
    if ([System.IO.File]::Exists($namesPath)) {
        $namesAttributes = [System.IO.File]::GetAttributes($namesPath)
        if (($namesAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or ($namesAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'names.json is not a regular file.'
        }
    }
    $feedBytes = [System.IO.File]::ReadAllBytes($feedPath)
    $decodeOffset = 0
    if ($feedBytes.Length -ge 3 -and $feedBytes[0] -eq 239 -and $feedBytes[1] -eq 187 -and $feedBytes[2] -eq 191) {
        $decodeOffset = 3
    }
    try {
        $strictUtf8 = New-Object System.Text.UTF8Encoding -ArgumentList $false, $true
        $feedText = $strictUtf8.GetString($feedBytes, $decodeOffset, $feedBytes.Length - $decodeOffset)
    } catch {
        throw 'feed.jsonl is not valid UTF-8.'
    }
    if ($feedText.Length -eq 0) {
        throw 'feed.jsonl is empty.'
    }
    $activeNames = New-Object 'System.Collections.Generic.Dictionary[string,bool]'
    $resultSeen = $false
    $lineStart = 0
    $feedLength = $feedText.Length
    while ($true) {
        if ($lineStart -gt $feedLength) {
            break
        }
        $lineFeedIndex = $feedText.IndexOf([char]10, $lineStart)
        if ($lineFeedIndex -lt 0) {
            if ($lineStart -eq $feedLength) {
                break
            }
            $lineText = $feedText.Substring($lineStart)
            $hasMoreLines = $false
        } else {
            $lineText = $feedText.Substring($lineStart, $lineFeedIndex - $lineStart)
            if ($lineText.Length -gt 0 -and [int]$lineText[$lineText.Length - 1] -eq 13) {
                $lineText = $lineText.Substring(0, $lineText.Length - 1)
            }
            $lineStart = $lineFeedIndex + 1
            if ($lineStart -eq $feedLength) {
                $hasMoreLines = $false
            } else {
                $hasMoreLines = $true
            }
        }
        if ($resultSeen) {
            throw 'Trailing input after result.'
        }
        $eventMap = ConvertFrom-JsonLine $lineText
        if (-not ($eventMap -is [System.Collections.IDictionary])) {
            throw 'Protocol line is not a JSON object.'
        }
        if ($eventMap.Count -ne 2) {
            throw 'Protocol line does not have exactly kind and payload.'
        }
        if (-not $eventMap.ContainsKey('kind')) {
            throw 'Protocol line has no kind.'
        }
        $kindValue = $eventMap['kind']
        if (-not ($kindValue -is [string])) {
            throw 'Protocol kind is not a string.'
        }
        if ($kindValue -cne 'log' -and $kindValue -cne 'progress' -and $kindValue -cne 'data' -and $kindValue -cne 'result' -and $kindValue -cne 'error') {
            throw 'Unknown protocol kind.'
        }
        if (-not $eventMap.ContainsKey($kindValue)) {
            throw 'Protocol payload is missing.'
        }
        $payloadValue = $eventMap[$kindValue]
        if ($kindValue -ceq 'result') {
            $resultSeen = $true
        } elseif ($kindValue -ceq 'error') {
            throw 'Error event in feed.'
        } elseif ($kindValue -ceq 'data') {
            if (-not ($payloadValue -is [System.Collections.IDictionary])) {
                throw 'Data payload is not an object.'
            }
            if ($payloadValue.Count -ne 1) {
                throw 'Data payload does not have exactly rows.'
            }
            if (-not $payloadValue.ContainsKey('rows')) {
                throw 'Data payload has no rows.'
            }
            $rowsValue = $payloadValue['rows']
            if (-not ($rowsValue -is [System.Collections.IList])) {
                throw 'Data rows is not an array.'
            }
            for ($rowIndex = 0; $rowIndex -lt $rowsValue.Count; $rowIndex = $rowIndex + 1) {
                $rowValue = $rowsValue[$rowIndex]
                if (-not ($rowValue -is [System.Collections.IDictionary])) {
                    throw 'Data row is not an object.'
                }
                if (-not $rowValue.ContainsKey('active') -or -not $rowValue.ContainsKey('name')) {
                    throw 'Data row is missing a required field.'
                }
                $activeValue = $rowValue['active']
                $nameValue = $rowValue['name']
                if (-not ($activeValue -is [bool])) {
                    throw 'Data row active is not a boolean.'
                }
                if (-not ($nameValue -is [string]) -or $nameValue.Length -eq 0) {
                    throw 'Data row name is not a nonempty string.'
                }
                if ($activeValue -eq $true) {
                    $activeNames[$nameValue] = $true
                }
            }
        }
        if (-not $hasMoreLines) {
            break
        }
    }
    if (-not $resultSeen) {
        throw 'Final result is missing.'
    }

    $keyToName = New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $sortKeys = New-Object 'System.Collections.Generic.List[string]'
    foreach ($nameKey in $activeNames.Keys) {
        $sortKey = Get-CodepointSortKey $nameKey
        $keyToName.Add($sortKey, $nameKey)
        $sortKeys.Add($sortKey)
    }
    $sortKeys.Sort([System.StringComparer]::Ordinal)
    $jsonBuilder = New-Object System.Text.StringBuilder
    $null = $jsonBuilder.Append('[')
    $firstOutput = $true
    for ($keyIndex = 0; $keyIndex -lt $sortKeys.Count; $keyIndex = $keyIndex + 1) {
        if (-not $firstOutput) {
            $null = $jsonBuilder.Append(',')
        }
        $firstOutput = $false
        $outputName = $keyToName[$sortKeys[$keyIndex]]
        $null = $jsonBuilder.Append((ConvertTo-JsonString $outputName))
    }
    $null = $jsonBuilder.Append(']')
    $outputText = $jsonBuilder.ToString()
    $outputEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $false
    $outputBytes = $outputEncoding.GetBytes($outputText)

    do {
        $tempPath = [System.IO.Path]::Combine($rootPath, '.names.' + [System.Guid]::NewGuid().ToString('N') + '.tmp')
    } while ([System.IO.File]::Exists($tempPath) -or [System.IO.Directory]::Exists($tempPath))
    [System.IO.File]::WriteAllBytes($tempPath, $outputBytes)
    if ([System.IO.File]::Exists($namesPath)) {
        [System.IO.File]::Replace($tempPath, $namesPath, [NullString]::Value)
    } else {
        [System.IO.File]::Move($tempPath, $namesPath)
    }
    $tempPath = $null
} catch {
    $exitCode = 1
    $failureText = $_.Exception.Message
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

if ($exitCode -ne 0) {
    try {
        [Console]::Error.WriteLine($failureText)
    } catch {
    }
    exit 1
}
exit 0
