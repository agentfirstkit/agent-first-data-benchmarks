$ErrorActionPreference = 'Stop'

function Skip-JsonWhitespace {
    while ($script:jsonPosition -lt $script:jsonText.Length) {
        $whitespaceChar = $script:jsonText[$script:jsonPosition]
        if ($whitespaceChar -eq ' ' -or $whitespaceChar -eq "`t" -or $whitespaceChar -eq "`r" -or $whitespaceChar -eq "`n") {
            $script:jsonPosition++
        }
        else {
            break
        }
    }
}

function Read-JsonString {
    if ($script:jsonPosition -ge $script:jsonText.Length -or $script:jsonText[$script:jsonPosition] -ne '"') {
        throw 'Expected a JSON string.'
    }

    $stringStart = $script:jsonPosition
    $script:jsonPosition++
    $stringClosed = $false
    while ($script:jsonPosition -lt $script:jsonText.Length) {
        $stringChar = $script:jsonText[$script:jsonPosition]
        if ($stringChar -eq '"') {
            $script:jsonPosition++
            $stringClosed = $true
            break
        }
        if ([int]$stringChar -lt 0x20) {
            throw 'A JSON string contains an unescaped control character.'
        }
        if ($stringChar -eq '\') {
            $script:jsonPosition++
            if ($script:jsonPosition -ge $script:jsonText.Length) {
                throw 'Incomplete JSON string escape.'
            }
            $escapeChar = $script:jsonText[$script:jsonPosition]
            if ($escapeChar -eq 'u') {
                if (($script:jsonPosition + 4) -ge $script:jsonText.Length) {
                    throw 'Incomplete Unicode escape.'
                }
                for ($hexIndex = 1; $hexIndex -le 4; $hexIndex++) {
                    $hexChar = $script:jsonText[$script:jsonPosition + $hexIndex]
                    if (-not (($hexChar -ge '0' -and $hexChar -le '9') -or
                              ($hexChar -ge 'a' -and $hexChar -le 'f') -or
                              ($hexChar -ge 'A' -and $hexChar -le 'F'))) {
                        throw 'Invalid Unicode escape.'
                    }
                }
                $script:jsonPosition += 5
            }
            elseif ($escapeChar -eq '"' -or $escapeChar -eq '\' -or $escapeChar -eq '/' -or
                    $escapeChar -eq 'b' -or $escapeChar -eq 'f' -or $escapeChar -eq 'n' -or
                    $escapeChar -eq 'r' -or $escapeChar -eq 't') {
                $script:jsonPosition++
            }
            else {
                throw 'Invalid JSON string escape.'
            }
        }
        else {
            $script:jsonPosition++
        }
    }
    if (-not $stringClosed) {
        throw 'Unterminated JSON string.'
    }

    $rawString = $script:jsonText.Substring($stringStart, $script:jsonPosition - $stringStart)
    try {
        $decodedString = ConvertFrom-Json -InputObject $rawString -ErrorAction Stop
    }
    catch {
        throw 'Invalid JSON string encoding.'
    }
    if ($decodedString -isnot [string]) {
        throw 'Invalid JSON string.'
    }
    return $decodedString
}

function Read-JsonValue {
    param([int]$focusLevel)

    Skip-JsonWhitespace
    if ($script:jsonPosition -ge $script:jsonText.Length) {
        throw 'Expected a JSON value.'
    }

    $valueChar = $script:jsonText[$script:jsonPosition]
    if ($valueChar -eq '{') {
        if ($focusLevel -eq 2) { $script:targetKind = 'other' }
        $script:jsonPosition++
        Skip-JsonWhitespace
        if ($script:jsonPosition -lt $script:jsonText.Length -and $script:jsonText[$script:jsonPosition] -eq '}') {
            $script:jsonPosition++
            return
        }
        while ($true) {
            Skip-JsonWhitespace
            $propertyName = Read-JsonString
            Skip-JsonWhitespace
            if ($script:jsonPosition -ge $script:jsonText.Length -or $script:jsonText[$script:jsonPosition] -ne ':') {
                throw 'Expected a colon after a JSON object key.'
            }
            $script:jsonPosition++

            $childFocus = 0
            if ($focusLevel -eq 0 -and $propertyName -ceq 'limits') {
                $childFocus = 1
            }
            elseif ($focusLevel -eq 1 -and $propertyName -ceq 'workers') {
                $childFocus = 2
                $script:targetFound = $true
            }
            Read-JsonValue $childFocus

            Skip-JsonWhitespace
            if ($script:jsonPosition -ge $script:jsonText.Length) {
                throw 'Unterminated JSON object.'
            }
            if ($script:jsonText[$script:jsonPosition] -eq '}') {
                $script:jsonPosition++
                break
            }
            if ($script:jsonText[$script:jsonPosition] -ne ',') {
                throw 'Expected a comma or closing brace in a JSON object.'
            }
            $script:jsonPosition++
        }
        return
    }

    if ($valueChar -eq '[') {
        if ($focusLevel -eq 2) { $script:targetKind = 'other' }
        $script:jsonPosition++
        Skip-JsonWhitespace
        if ($script:jsonPosition -lt $script:jsonText.Length -and $script:jsonText[$script:jsonPosition] -eq ']') {
            $script:jsonPosition++
            return
        }
        while ($true) {
            Read-JsonValue 0
            Skip-JsonWhitespace
            if ($script:jsonPosition -ge $script:jsonText.Length) {
                throw 'Unterminated JSON array.'
            }
            if ($script:jsonText[$script:jsonPosition] -eq ']') {
                $script:jsonPosition++
                break
            }
            if ($script:jsonText[$script:jsonPosition] -ne ',') {
                throw 'Expected a comma or closing bracket in a JSON array.'
            }
            $script:jsonPosition++
        }
        return
    }

    if ($valueChar -eq '"') {
        if ($focusLevel -eq 2) { $script:targetKind = 'other' }
        [void](Read-JsonString)
        return
    }

    if ($valueChar -eq '-' -or ($valueChar -ge '0' -and $valueChar -le '9')) {
        $numberStart = $script:jsonPosition
        while ($script:jsonPosition -lt $script:jsonText.Length) {
            $numberChar = $script:jsonText[$script:jsonPosition]
            if (($numberChar -ge '0' -and $numberChar -le '9') -or $numberChar -eq '-' -or $numberChar -eq '+' -or
                $numberChar -eq '.' -or $numberChar -eq 'e' -or $numberChar -eq 'E') {
                $script:jsonPosition++
            }
            else {
                break
            }
        }
        $numberToken = $script:jsonText.Substring($numberStart, $script:jsonPosition - $numberStart)
        if ($numberToken -cnotmatch '\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\z') {
            throw 'Invalid JSON number.'
        }
        if ($focusLevel -eq 2) {
            $script:targetKind = 'number'
            $script:targetToken = $numberToken
            $script:targetStart = $numberStart
            $script:targetEnd = $script:jsonPosition
            if ($numberToken -cnotmatch '\A-?(?:0|[1-9][0-9]*)\z') {
                $script:targetKind = 'noninteger'
            }
        }
        return
    }

    foreach ($literalToken in @('true', 'false', 'null')) {
        if ($script:jsonPosition + $literalToken.Length -le $script:jsonText.Length -and
            $script:jsonText.Substring($script:jsonPosition, $literalToken.Length) -ceq $literalToken) {
            if ($focusLevel -eq 2) { $script:targetKind = 'other' }
            $script:jsonPosition += $literalToken.Length
            return
        }
    }
    throw 'Invalid JSON value.'
}

try {
    if ($args.Count -ne 1 -or [string]::IsNullOrEmpty([string]$args[0])) {
        throw 'Expected exactly one positional ROOT directory argument.'
    }

    $rootPath = [IO.Path]::GetFullPath([string]$args[0])
    if (-not [IO.Directory]::Exists($rootPath)) {
        throw 'ROOT is not an existing directory.'
    }
    $jsonPath = [IO.Path]::Combine($rootPath, 'engine.json')
    if (-not [IO.File]::Exists($jsonPath)) {
        throw 'engine.json is missing or is not a regular file.'
    }

    $afdataOutput = @(& afdata read $jsonPath '/limits/workers' --raw --require-type integer --max-input-bytes 2147483647 2>&1)
    $afdataStatus = $LASTEXITCODE
    if ($afdataStatus -ne 0) {
        throw 'afdata could not read limits.workers as an integer.'
    }
    if ($afdataOutput.Count -ne 1) {
        throw 'afdata returned an unexpected integer result.'
    }
    $afdataInteger = [string]$afdataOutput[0]
    if ($afdataInteger -cnotmatch '\A-?(?:0|[1-9][0-9]*)\z') {
        throw 'afdata returned a non-integer result.'
    }

    $originalBytes = [IO.File]::ReadAllBytes($jsonPath)
    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    $hasUtf8Bom = $originalBytes.Length -ge 3 -and $originalBytes[0] -eq 0xEF -and $originalBytes[1] -eq 0xBB -and $originalBytes[2] -eq 0xBF
    if ($hasUtf8Bom) {
        $jsonText = $utf8Strict.GetString($originalBytes, 3, $originalBytes.Length - 3)
    }
    else {
        $jsonText = $utf8Strict.GetString($originalBytes)
    }

    $script:jsonPosition = 0
    $script:targetFound = $false
    $script:targetKind = 'missing'
    $script:targetToken = $null
    $script:targetStart = -1
    $script:targetEnd = -1
    Read-JsonValue 0
    Skip-JsonWhitespace
    if ($script:jsonPosition -ne $jsonText.Length) {
        throw 'Unexpected bytes after the JSON value.'
    }
    if (-not $script:targetFound) {
        throw 'limits.workers is missing.'
    }
    if ($script:targetKind -ne 'number') {
        throw 'limits.workers must be a JSON integer token without a fraction or exponent.'
    }

    $lexicalInteger = [string]$script:targetToken
    if ($lexicalInteger -ceq '-0') { $lexicalInteger = '0' }
    $reportedInteger = $afdataInteger
    if ($reportedInteger -ceq '-0') { $reportedInteger = '0' }
    if ($lexicalInteger -cne $reportedInteger) {
        throw 'afdata and the exact JSON integer token disagree.'
    }

    if ($reportedInteger -ceq '12') {
        exit 0
    }

    $replacementText = $jsonText.Substring(0, $script:targetStart) + '12' + $jsonText.Substring($script:targetEnd)
    $replacementPayload = $utf8Strict.GetBytes($replacementText)
    if ($hasUtf8Bom) {
        $replacementBytes = New-Object byte[] ($replacementPayload.Length + 3)
        $replacementBytes[0] = 0xEF
        $replacementBytes[1] = 0xBB
        $replacementBytes[2] = 0xBF
        [Array]::Copy($replacementPayload, 0, $replacementBytes, 3, $replacementPayload.Length)
    }
    else {
        $replacementBytes = $replacementPayload
    }

    [IO.File]::WriteAllBytes($jsonPath, $replacementBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine(('solution.ps1: ' + $_.Exception.Message))
    exit 1
}
