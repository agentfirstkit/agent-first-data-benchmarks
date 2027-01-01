try {
    if ($args.Count -lt 1) { throw 'ROOT argument is required.' }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) { throw 'ROOT must not be empty.' }

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) { throw 'ROOT is not an existing directory.' }
    $workerPath = [System.IO.Path]::Combine($rootPath, 'worker.json')
    if (-not [System.IO.File]::Exists($workerPath)) { throw 'worker.json is missing.' }

    $script:jsonBytes = [System.IO.File]::ReadAllBytes($workerPath)
    $script:jsonLength = $script:jsonBytes.Length
    $script:jsonPosition = 0

    function Skip-JsonWhitespace {
        while ($script:jsonPosition -lt $script:jsonLength) {
            $whiteByte = [int]$script:jsonBytes[$script:jsonPosition]
            if (($whiteByte -eq 32) -or ($whiteByte -eq 9) -or ($whiteByte -eq 10) -or ($whiteByte -eq 13)) {
                $script:jsonPosition++
            } else {
                break
            }
        }
    }

    function Test-AsciiLetter([int]$code) {
        return (($code -ge 65 -and $code -le 90) -or ($code -ge 97 -and $code -le 122))
    }

    function Test-AsciiDigit([int]$code) {
        return ($code -ge 48 -and $code -le 57)
    }

    function Read-JsonKey {
        if ($script:jsonPosition -ge $script:jsonLength -or [int]$script:jsonBytes[$script:jsonPosition] -ne 34) {
            throw 'Expected a JSON object key.'
        }
        $script:jsonPosition++
        $keyBuilder = New-Object System.Text.StringBuilder
        $closedKey = $false
        while ($script:jsonPosition -lt $script:jsonLength) {
            $keyByte = [int]$script:jsonBytes[$script:jsonPosition]
            $script:jsonPosition++
            if ($keyByte -eq 34) {
                $closedKey = $true
                break
            }
            if ($keyByte -lt 32 -or $keyByte -ge 128) { throw 'Invalid character in JSON key.' }
            if ($keyByte -eq 92) {
                if ($script:jsonPosition -ge $script:jsonLength) { throw 'Incomplete JSON escape.' }
                $escapeByte = [int]$script:jsonBytes[$script:jsonPosition]
                $script:jsonPosition++
                switch ($escapeByte) {
                    34 { $keyCode = 34 }
                    92 { $keyCode = 92 }
                    47 { $keyCode = 47 }
                    98 { $keyCode = 8 }
                    102 { $keyCode = 12 }
                    110 { $keyCode = 10 }
                    114 { $keyCode = 13 }
                    116 { $keyCode = 9 }
                    117 {
                        if ($script:jsonPosition + 4 -gt $script:jsonLength) { throw 'Incomplete Unicode escape.' }
                        $keyCode = 0
                        for ($hexIndex = 0; $hexIndex -lt 4; $hexIndex++) {
                            $hexByte = [int]$script:jsonBytes[$script:jsonPosition]
                            $script:jsonPosition++
                            if ($hexByte -ge 48 -and $hexByte -le 57) { $hexValue = $hexByte - 48 }
                            elseif ($hexByte -ge 65 -and $hexByte -le 70) { $hexValue = $hexByte - 55 }
                            elseif ($hexByte -ge 97 -and $hexByte -le 102) { $hexValue = $hexByte - 87 }
                            else { throw 'Invalid Unicode escape.' }
                            $keyCode = ($keyCode * 16) + $hexValue
                        }
                    }
                    default { throw 'Invalid JSON escape.' }
                }
                $null = $keyBuilder.Append([char]$keyCode)
            } else {
                $null = $keyBuilder.Append([char]$keyByte)
            }
        }
        if (-not $closedKey) { throw 'Unterminated JSON key.' }

        $decodedKey = $keyBuilder.ToString()
        if ($decodedKey.Length -eq 0) { throw 'JSON keys must be ASCII identifiers.' }
        for ($keyIndex = 0; $keyIndex -lt $decodedKey.Length; $keyIndex++) {
            $keyCode = [int][char]$decodedKey[$keyIndex]
            if ($keyIndex -eq 0) {
                if (-not (Test-AsciiLetter $keyCode) -and $keyCode -ne 95) { throw 'JSON keys must be ASCII identifiers.' }
            } else {
                if (-not (Test-AsciiLetter $keyCode) -and -not (Test-AsciiDigit $keyCode) -and $keyCode -ne 95) {
                    throw 'JSON keys must be ASCII identifiers.'
                }
            }
        }
        return $decodedKey
    }

    function Read-JsonStringValue {
        $script:jsonPosition++
        while ($script:jsonPosition -lt $script:jsonLength) {
            $stringByte = [int]$script:jsonBytes[$script:jsonPosition]
            $script:jsonPosition++
            if ($stringByte -eq 34) { return [pscustomobject]@{ Kind = 'string'; Integer = $false; Start = -1; End = -1; Text = '' } }
            if ((Test-AsciiLetter $stringByte) -or (Test-AsciiDigit $stringByte)) { continue }
            throw 'Invalid JSON string value.'
        }
        throw 'Unterminated JSON string value.'
    }

    function Read-JsonLiteral([string]$literal, [string]$kind) {
        $literalBytes = [System.Text.Encoding]::ASCII.GetBytes($literal)
        $literalStart = $script:jsonPosition
        if ($literalStart + $literalBytes.Length -gt $script:jsonLength) { throw 'Invalid JSON literal.' }
        for ($literalIndex = 0; $literalIndex -lt $literalBytes.Length; $literalIndex++) {
            if ([int]$script:jsonBytes[$script:jsonPosition] -ne [int]$literalBytes[$literalIndex]) { throw 'Invalid JSON literal.' }
            $script:jsonPosition++
        }
        return [pscustomobject]@{ Kind = $kind; Integer = $false; Start = $literalStart; End = $script:jsonPosition; Text = $literal }
    }

    function Read-JsonNumber {
        $numberStart = $script:jsonPosition
        $isInteger = $true
        if ([int]$script:jsonBytes[$script:jsonPosition] -eq 45) {
            $script:jsonPosition++
            if ($script:jsonPosition -ge $script:jsonLength) { throw 'Invalid JSON number.' }
        }

        $numberByte = [int]$script:jsonBytes[$script:jsonPosition]
        if ($numberByte -eq 48) {
            $script:jsonPosition++
            if ($script:jsonPosition -lt $script:jsonLength -and (Test-AsciiDigit ([int]$script:jsonBytes[$script:jsonPosition]))) {
                throw 'Invalid JSON number.'
            }
        } elseif ($numberByte -ge 49 -and $numberByte -le 57) {
            $script:jsonPosition++
            while ($script:jsonPosition -lt $script:jsonLength -and (Test-AsciiDigit ([int]$script:jsonBytes[$script:jsonPosition]))) {
                $script:jsonPosition++
            }
        } else { throw 'Invalid JSON number.' }

        if ($script:jsonPosition -lt $script:jsonLength -and [int]$script:jsonBytes[$script:jsonPosition] -eq 46) {
            $isInteger = $false
            $script:jsonPosition++
            if ($script:jsonPosition -ge $script:jsonLength -or -not (Test-AsciiDigit ([int]$script:jsonBytes[$script:jsonPosition]))) { throw 'Invalid JSON fraction.' }
            while ($script:jsonPosition -lt $script:jsonLength -and (Test-AsciiDigit ([int]$script:jsonBytes[$script:jsonPosition]))) {
                $script:jsonPosition++
            }
        }

        if ($script:jsonPosition -lt $script:jsonLength -and (([int]$script:jsonBytes[$script:jsonPosition] -eq 69) -or ([int]$script:jsonBytes[$script:jsonPosition] -eq 101))) {
            $isInteger = $false
            $script:jsonPosition++
            if ($script:jsonPosition -lt $script:jsonLength -and (([int]$script:jsonBytes[$script:jsonPosition] -eq 43) -or ([int]$script:jsonBytes[$script:jsonPosition] -eq 45))) { $script:jsonPosition++ }
            if ($script:jsonPosition -ge $script:jsonLength -or -not (Test-AsciiDigit ([int]$script:jsonBytes[$script:jsonPosition]))) { throw 'Invalid JSON exponent.' }
            while ($script:jsonPosition -lt $script:jsonLength -and (Test-AsciiDigit ([int]$script:jsonBytes[$script:jsonPosition]))) {
                $script:jsonPosition++
            }
        }

        $numberText = [System.Text.Encoding]::ASCII.GetString($script:jsonBytes, $numberStart, $script:jsonPosition - $numberStart)
        return [pscustomobject]@{ Kind = 'number'; Integer = $isInteger; Start = $numberStart; End = $script:jsonPosition; Text = $numberText }
    }

    function Read-JsonValue {
        Skip-JsonWhitespace
        if ($script:jsonPosition -ge $script:jsonLength) { throw 'Missing JSON value.' }
        $valueByte = [int]$script:jsonBytes[$script:jsonPosition]
        if ($valueByte -eq 34) { return Read-JsonStringValue }
        if ($valueByte -eq 116) { return Read-JsonLiteral 'true' 'boolean' }
        if ($valueByte -eq 102) { return Read-JsonLiteral 'false' 'boolean' }
        if ($valueByte -eq 110) { return Read-JsonLiteral 'null' 'null' }
        if ($valueByte -eq 45 -or (Test-AsciiDigit $valueByte)) { return Read-JsonNumber }
        throw 'JSON values must be primitive values.'
    }

    Skip-JsonWhitespace
    if ($script:jsonPosition -ge $script:jsonLength -or [int]$script:jsonBytes[$script:jsonPosition] -ne 123) { throw 'Expected a JSON object.' }
    $script:jsonPosition++
    Skip-JsonWhitespace

    $uniqueKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $activeFound = $false
    $attemptsFound = $false
    $activeValue = $null
    $attemptsValue = $null

    if ($script:jsonPosition -lt $script:jsonLength -and [int]$script:jsonBytes[$script:jsonPosition] -ne 125) {
        while ($true) {
            Skip-JsonWhitespace
            $memberKey = Read-JsonKey
            if (-not $uniqueKeys.Add($memberKey)) { throw 'Duplicate JSON key.' }
            Skip-JsonWhitespace
            if ($script:jsonPosition -ge $script:jsonLength -or [int]$script:jsonBytes[$script:jsonPosition] -ne 58) { throw 'Expected a colon after JSON key.' }
            $script:jsonPosition++
            $memberValue = Read-JsonValue

            if ($memberKey -ceq 'active') {
                $activeFound = $true
                $activeValue = $memberValue
            } elseif ($memberKey -ceq 'attempts') {
                $attemptsFound = $true
                $attemptsValue = $memberValue
            }

            Skip-JsonWhitespace
            if ($script:jsonPosition -ge $script:jsonLength) { throw 'Unterminated JSON object.' }
            $delimiterByte = [int]$script:jsonBytes[$script:jsonPosition]
            if ($delimiterByte -eq 125) { break }
            if ($delimiterByte -ne 44) { throw 'Expected a comma or closing brace.' }
            $script:jsonPosition++
        }
    }

    if ($script:jsonPosition -ge $script:jsonLength -or [int]$script:jsonBytes[$script:jsonPosition] -ne 125) { throw 'Expected a closing brace.' }
    $script:jsonPosition++
    Skip-JsonWhitespace
    if ($script:jsonPosition -ne $script:jsonLength) { throw 'Unexpected data after JSON object.' }

    if (-not $activeFound) { throw 'Required field active is missing.' }
    if ($activeValue.Kind -cne 'boolean') { throw 'Field active must be a boolean.' }

    if ($activeValue.Text -ceq 'true') {
        if (-not $attemptsFound) { throw 'Required field attempts is missing.' }
        if ($attemptsValue.Kind -cne 'number' -or -not $attemptsValue.Integer) { throw 'Field attempts must be an integer.' }
        if ($attemptsValue.Text -cne '6') {
            $replacementBytes = [System.Text.Encoding]::ASCII.GetBytes('6')
            $newBytes = New-Object byte[] ($script:jsonLength - ($attemptsValue.End - $attemptsValue.Start) + 1)
            if ($attemptsValue.Start -gt 0) { [System.Array]::Copy($script:jsonBytes, 0, $newBytes, 0, $attemptsValue.Start) }
            $newBytes[$attemptsValue.Start] = $replacementBytes[0]
            $suffixLength = $script:jsonLength - $attemptsValue.End
            if ($suffixLength -gt 0) {
                [System.Array]::Copy($script:jsonBytes, $attemptsValue.End, $newBytes, $attemptsValue.Start + 1, $suffixLength)
            }
            [System.IO.File]::WriteAllBytes($workerPath, $newBytes)
        }
    }

    exit 0
}
catch {
    [System.Console]::Error.WriteLine('solution.ps1: invalid input or operation failed.')
    exit 1
}
