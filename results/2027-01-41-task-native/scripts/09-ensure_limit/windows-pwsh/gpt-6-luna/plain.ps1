$ErrorActionPreference = 'Stop'

function Skip-JsonSpace {
    while ($script:JsonPos -lt $script:JsonText.Length) {
        $spaceCode = [int][char]$script:JsonText[$script:JsonPos]
        if (($spaceCode -eq 32) -or ($spaceCode -eq 9) -or ($spaceCode -eq 10) -or ($spaceCode -eq 13)) {
            $script:JsonPos = $script:JsonPos + 1
        }
        else {
            break
        }
    }
}

function Parse-JsonString {
    if (($script:JsonPos -ge $script:JsonText.Length) -or ([int][char]$script:JsonText[$script:JsonPos] -ne 34)) {
        throw 'Expected a JSON string.'
    }
    $script:JsonPos = $script:JsonPos + 1
    $stringBuilder = New-Object System.Text.StringBuilder
    while ($script:JsonPos -lt $script:JsonText.Length) {
        $stringCode = [int][char]$script:JsonText[$script:JsonPos]
        $script:JsonPos = $script:JsonPos + 1
        if ($stringCode -eq 34) {
            return $stringBuilder.ToString()
        }
        if ($stringCode -lt 32) {
            throw 'Unescaped control character in JSON string.'
        }
        if ($stringCode -ne 92) {
            $null = $stringBuilder.Append([char]$stringCode)
            continue
        }
        if ($script:JsonPos -ge $script:JsonText.Length) {
            throw 'Incomplete JSON escape.'
        }
        $escapeChar = [string]$script:JsonText[$script:JsonPos]
        $script:JsonPos = $script:JsonPos + 1
        switch -CaseSensitive ($escapeChar) {
            '"' { $null = $stringBuilder.Append([char]34) }
            '\' { $null = $stringBuilder.Append([char]92) }
            '/' { $null = $stringBuilder.Append([char]47) }
            'b' { $null = $stringBuilder.Append([char]8) }
            'f' { $null = $stringBuilder.Append([char]12) }
            'n' { $null = $stringBuilder.Append([char]10) }
            'r' { $null = $stringBuilder.Append([char]13) }
            't' { $null = $stringBuilder.Append([char]9) }
            'u' {
                if (($script:JsonPos + 4) -gt $script:JsonText.Length) {
                    throw 'Incomplete Unicode escape.'
                }
                $hexPart = $script:JsonText.Substring($script:JsonPos, 4)
                for ($hexIndex = 0; $hexIndex -lt 4; $hexIndex++) {
                    $hexCode = [int][char]$hexPart[$hexIndex]
                    $validHex = (($hexCode -ge 48) -and ($hexCode -le 57)) -or (($hexCode -ge 65) -and ($hexCode -le 70)) -or (($hexCode -ge 97) -and ($hexCode -le 102))
                    if (-not $validHex) {
                        throw 'Invalid Unicode escape.'
                    }
                }
                $unicodeCode = [Convert]::ToInt32($hexPart, 16)
                $null = $stringBuilder.Append([char]$unicodeCode)
                $script:JsonPos = $script:JsonPos + 4
            }
            default { throw 'Invalid JSON string escape.' }
        }
    }
    throw 'Unterminated JSON string.'
}

function Parse-JsonNumber {
    $integerForm = $true
    if ($script:JsonPos -lt $script:JsonText.Length) {
        if ([int][char]$script:JsonText[$script:JsonPos] -eq 45) {
            $script:JsonPos = $script:JsonPos + 1
        }
    }
    if ($script:JsonPos -ge $script:JsonText.Length) {
        throw 'Invalid JSON number.'
    }
    $numberCode = [int][char]$script:JsonText[$script:JsonPos]
    if ($numberCode -eq 48) {
        $script:JsonPos = $script:JsonPos + 1
        if ($script:JsonPos -lt $script:JsonText.Length) {
            $numberCode = [int][char]$script:JsonText[$script:JsonPos]
            if (($numberCode -ge 48) -and ($numberCode -le 57)) {
                throw 'Leading zero in JSON number.'
            }
        }
    }
    elseif (($numberCode -ge 49) -and ($numberCode -le 57)) {
        while ($script:JsonPos -lt $script:JsonText.Length) {
            $numberCode = [int][char]$script:JsonText[$script:JsonPos]
            if (($numberCode -ge 48) -and ($numberCode -le 57)) {
                $script:JsonPos = $script:JsonPos + 1
            }
            else {
                break
            }
        }
    }
    else {
        throw 'Invalid JSON number.'
    }
    if ($script:JsonPos -lt $script:JsonText.Length) {
        if ([int][char]$script:JsonText[$script:JsonPos] -eq 46) {
            $integerForm = $false
            $script:JsonPos = $script:JsonPos + 1
            if ($script:JsonPos -ge $script:JsonText.Length) {
                throw 'Invalid JSON fraction.'
            }
            $numberCode = [int][char]$script:JsonText[$script:JsonPos]
            if (($numberCode -lt 48) -or ($numberCode -gt 57)) {
                throw 'Invalid JSON fraction.'
            }
            while ($script:JsonPos -lt $script:JsonText.Length) {
                $numberCode = [int][char]$script:JsonText[$script:JsonPos]
                if (($numberCode -ge 48) -and ($numberCode -le 57)) {
                    $script:JsonPos = $script:JsonPos + 1
                }
                else {
                    break
                }
            }
        }
    }
    if ($script:JsonPos -lt $script:JsonText.Length) {
        $numberCode = [int][char]$script:JsonText[$script:JsonPos]
        if (($numberCode -eq 69) -or ($numberCode -eq 101)) {
            $integerForm = $false
            $script:JsonPos = $script:JsonPos + 1
            if ($script:JsonPos -lt $script:JsonText.Length) {
                $numberCode = [int][char]$script:JsonText[$script:JsonPos]
                if (($numberCode -eq 43) -or ($numberCode -eq 45)) {
                    $script:JsonPos = $script:JsonPos + 1
                }
            }
            if ($script:JsonPos -ge $script:JsonText.Length) {
                throw 'Invalid JSON exponent.'
            }
            $numberCode = [int][char]$script:JsonText[$script:JsonPos]
            if (($numberCode -lt 48) -or ($numberCode -gt 57)) {
                throw 'Invalid JSON exponent.'
            }
            while ($script:JsonPos -lt $script:JsonText.Length) {
                $numberCode = [int][char]$script:JsonText[$script:JsonPos]
                if (($numberCode -ge 48) -and ($numberCode -le 57)) {
                    $script:JsonPos = $script:JsonPos + 1
                }
                else {
                    break
                }
            }
        }
    }
    return $integerForm
}

function Parse-JsonLiteral {
    param([string]$LiteralText)
    if (($script:JsonPos + $LiteralText.Length) -gt $script:JsonText.Length) {
        throw 'Invalid JSON literal.'
    }
    if ([string]::CompareOrdinal($script:JsonText, $script:JsonPos, $LiteralText, 0, $LiteralText.Length) -ne 0) {
        throw 'Invalid JSON literal.'
    }
    $script:JsonPos = $script:JsonPos + $LiteralText.Length
}

function Parse-JsonArray {
    $script:JsonPos = $script:JsonPos + 1
    Skip-JsonSpace
    if (($script:JsonPos -lt $script:JsonText.Length) -and ([int][char]$script:JsonText[$script:JsonPos] -eq 93)) {
        $script:JsonPos = $script:JsonPos + 1
        return
    }
    while ($true) {
        Parse-JsonValue 0
        Skip-JsonSpace
        if ($script:JsonPos -ge $script:JsonText.Length) {
            throw 'Unterminated JSON array.'
        }
        $arrayCode = [int][char]$script:JsonText[$script:JsonPos]
        if ($arrayCode -eq 93) {
            $script:JsonPos = $script:JsonPos + 1
            return
        }
        if ($arrayCode -ne 44) {
            throw 'Expected a comma or closing bracket.'
        }
        $script:JsonPos = $script:JsonPos + 1
        Skip-JsonSpace
    }
}

function Parse-JsonObject {
    param([int]$ObjectMode)
    $script:JsonPos = $script:JsonPos + 1
    Skip-JsonSpace
    if (($script:JsonPos -lt $script:JsonText.Length) -and ([int][char]$script:JsonText[$script:JsonPos] -eq 125)) {
        $script:JsonPos = $script:JsonPos + 1
        return
    }
    while ($true) {
        if (($script:JsonPos -ge $script:JsonText.Length) -or ([int][char]$script:JsonText[$script:JsonPos] -ne 34)) {
            throw 'Expected a JSON object key.'
        }
        $propertyName = Parse-JsonString
        Skip-JsonSpace
        if (($script:JsonPos -ge $script:JsonText.Length) -or ([int][char]$script:JsonText[$script:JsonPos] -ne 58)) {
            throw 'Expected a colon after JSON object key.'
        }
        $script:JsonPos = $script:JsonPos + 1
        Skip-JsonSpace
        if (($ObjectMode -eq 3) -and [string]::Equals($propertyName, 'limits', [System.StringComparison]::Ordinal)) {
            $script:FoundLimits = $true
            Parse-JsonValue 1
        }
        elseif (($ObjectMode -eq 1) -and [string]::Equals($propertyName, 'workers', [System.StringComparison]::Ordinal)) {
            $script:FoundWorkers = $true
            Parse-JsonValue 2
        }
        else {
            Parse-JsonValue 0
        }
        Skip-JsonSpace
        if ($script:JsonPos -ge $script:JsonText.Length) {
            throw 'Unterminated JSON object.'
        }
        $objectCode = [int][char]$script:JsonText[$script:JsonPos]
        if ($objectCode -eq 125) {
            $script:JsonPos = $script:JsonPos + 1
            return
        }
        if ($objectCode -ne 44) {
            throw 'Expected a comma or closing brace.'
        }
        $script:JsonPos = $script:JsonPos + 1
        Skip-JsonSpace
    }
}

function Parse-JsonValue {
    param([int]$ValueMode)
    Skip-JsonSpace
    if ($script:JsonPos -ge $script:JsonText.Length) {
        throw 'Expected a JSON value.'
    }
    $valueCode = [int][char]$script:JsonText[$script:JsonPos]
    if ($ValueMode -eq 2) {
        if (($valueCode -ne 45) -and (($valueCode -lt 48) -or ($valueCode -gt 57))) {
            throw 'limits.workers must be a JSON integer.'
        }
        $script:TargetStart = $script:JsonPos
        $targetIsInteger = Parse-JsonNumber
        if (-not $targetIsInteger) {
            throw 'limits.workers must be a JSON integer without a fraction or exponent.'
        }
        $script:TargetEnd = $script:JsonPos
        $script:TargetToken = $script:JsonText.Substring($script:TargetStart, $script:TargetEnd - $script:TargetStart)
        return
    }
    if ($ValueMode -eq 1) {
        if ($valueCode -ne 123) {
            throw 'limits must be a JSON object.'
        }
        Parse-JsonObject 1
        return
    }
    if ($valueCode -eq 123) {
        Parse-JsonObject 0
    }
    elseif ($valueCode -eq 91) {
        Parse-JsonArray
    }
    elseif ($valueCode -eq 34) {
        $null = Parse-JsonString
    }
    elseif (($valueCode -eq 116)) {
        Parse-JsonLiteral 'true'
    }
    elseif (($valueCode -eq 102)) {
        Parse-JsonLiteral 'false'
    }
    elseif (($valueCode -eq 110)) {
        Parse-JsonLiteral 'null'
    }
    elseif (($valueCode -eq 45) -or (($valueCode -ge 48) -and ($valueCode -le 57))) {
        $null = Parse-JsonNumber
    }
    else {
        throw 'Invalid JSON value.'
    }
}

try {
    if ($args.Count -lt 1) {
        throw 'ROOT directory argument is required.'
    }
    $script:RootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($script:RootArgument)) {
        throw 'ROOT directory argument is empty.'
    }
    $script:RootFullPath = [System.IO.Path]::GetFullPath($script:RootArgument)
    if (-not [System.IO.Directory]::Exists($script:RootFullPath)) {
        throw 'ROOT directory does not exist.'
    }
    $script:EnginePath = [System.IO.Path]::Combine($script:RootFullPath, 'engine.json')
    if (-not [System.IO.File]::Exists($script:EnginePath)) {
        throw 'engine.json does not exist.'
    }
    $script:OriginalBytes = [System.IO.File]::ReadAllBytes($script:EnginePath)
    $script:Utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)
    $script:JsonText = $script:Utf8Strict.GetString($script:OriginalBytes)
    $script:JsonPos = 0
    if (($script:JsonText.Length -gt 0) -and ([int][char]$script:JsonText[0] -eq 65279)) {
        $script:JsonPos = 1
    }
    $script:FoundLimits = $false
    $script:FoundWorkers = $false
    $script:TargetStart = -1
    $script:TargetEnd = -1
    $script:TargetToken = ''
    Skip-JsonSpace
    if (($script:JsonPos -ge $script:JsonText.Length) -or ([int][char]$script:JsonText[$script:JsonPos] -ne 123)) {
        throw 'The JSON root must be an object.'
    }
    Parse-JsonObject 3
    Skip-JsonSpace
    if ($script:JsonPos -ne $script:JsonText.Length) {
        throw 'Unexpected data after the JSON value.'
    }
    if (-not $script:FoundLimits) {
        throw 'Missing limits field.'
    }
    if (-not $script:FoundWorkers) {
        throw 'Missing limits.workers field.'
    }
    if ($script:TargetToken -cne '12') {
        $script:UpdatedText = $script:JsonText.Substring(0, $script:TargetStart) + '12' + $script:JsonText.Substring($script:TargetEnd)
        $script:UpdatedBytes = $script:Utf8Strict.GetBytes($script:UpdatedText)
        [System.IO.File]::WriteAllBytes($script:EnginePath, $script:UpdatedBytes)
    }
    exit 0
}
catch {
    [System.Console]::Error.WriteLine('solution.ps1: invalid input or operation failed.')
    exit 1
}
