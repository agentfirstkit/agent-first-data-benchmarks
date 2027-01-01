function Skip-JsonWhitespace {
    while ($script:jsonIndex -lt $script:jsonText.Length) {
        $currentChar = $script:jsonText[$script:jsonIndex]
        if (($currentChar -eq ' ') -or ($currentChar -eq "`t") -or ($currentChar -eq "`r") -or ($currentChar -eq "`n")) {
            $script:jsonIndex++
        }
        else {
            break
        }
    }
}

function Read-JsonString {
    if (($script:jsonIndex -ge $script:jsonText.Length) -or ($script:jsonText[$script:jsonIndex] -ne '"')) {
        throw 'Expected JSON string.'
    }
    $script:jsonIndex++
    $builder = New-Object System.Text.StringBuilder
    while ($script:jsonIndex -lt $script:jsonText.Length) {
        $currentChar = $script:jsonText[$script:jsonIndex]
        $script:jsonIndex++
        if ($currentChar -eq '"') {
            $script:decodedString = $builder.ToString()
            return
        }
        if ([int]$currentChar -lt 0x20) {
            throw 'Unescaped control character in JSON string.'
        }
        if ($currentChar -ne '\') {
            [void]$builder.Append($currentChar)
            continue
        }
        if ($script:jsonIndex -ge $script:jsonText.Length) {
            throw 'Incomplete JSON escape.'
        }
        $escapeChar = $script:jsonText[$script:jsonIndex]
        $script:jsonIndex++
        switch -CaseSensitive ($escapeChar) {
            '"' { [void]$builder.Append('"') }
            '\' { [void]$builder.Append('\') }
            '/' { [void]$builder.Append('/') }
            'b' { [void]$builder.Append([char]8) }
            'f' { [void]$builder.Append([char]12) }
            'n' { [void]$builder.Append([char]10) }
            'r' { [void]$builder.Append([char]13) }
            't' { [void]$builder.Append([char]9) }
            'u' {
                if (($script:jsonIndex + 4) -gt $script:jsonText.Length) {
                    throw 'Incomplete Unicode escape.'
                }
                $hexText = $script:jsonText.Substring($script:jsonIndex, 4)
                if ($hexText -notmatch '\A[0-9A-Fa-f]{4}\z') {
                    throw 'Invalid Unicode escape.'
                }
                $unitValue = [Convert]::ToInt32($hexText, 16)
                [void]$builder.Append([char]$unitValue)
                $script:jsonIndex += 4
            }
            default { throw 'Invalid JSON escape.' }
        }
    }
    throw 'Unterminated JSON string.'
}

function Read-JsonNumber {
    $numberStart = $script:jsonIndex
    if (($script:jsonIndex -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonIndex] -eq '-')) {
        $script:jsonIndex++
    }
    if ($script:jsonIndex -ge $script:jsonText.Length) { throw 'Invalid JSON number.' }
    if ($script:jsonText[$script:jsonIndex] -eq '0') {
        $script:jsonIndex++
        if (($script:jsonIndex -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonIndex] -match '\A[0-9]\z')) {
            throw 'Leading zero in JSON number.'
        }
    }
    elseif ($script:jsonText[$script:jsonIndex] -match '\A[1-9]\z') {
        while (($script:jsonIndex -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonIndex] -match '\A[0-9]\z')) {
            $script:jsonIndex++
        }
    }
    else {
        throw 'Invalid JSON number.'
    }
    if (($script:jsonIndex -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonIndex] -eq '.')) {
        $script:jsonIndex++
        $fractionStart = $script:jsonIndex
        while (($script:jsonIndex -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonIndex] -match '\A[0-9]\z')) {
            $script:jsonIndex++
        }
        if ($script:jsonIndex -eq $fractionStart) { throw 'Invalid JSON fraction.' }
    }
    if (($script:jsonIndex -lt $script:jsonText.Length) -and (($script:jsonText[$script:jsonIndex] -eq 'e') -or ($script:jsonText[$script:jsonIndex] -eq 'E'))) {
        $script:jsonIndex++
        if (($script:jsonIndex -lt $script:jsonText.Length) -and (($script:jsonText[$script:jsonIndex] -eq '+') -or ($script:jsonText[$script:jsonIndex] -eq '-'))) {
            $script:jsonIndex++
        }
        $exponentStart = $script:jsonIndex
        while (($script:jsonIndex -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonIndex] -match '\A[0-9]\z')) {
            $script:jsonIndex++
        }
        if ($script:jsonIndex -eq $exponentStart) { throw 'Invalid JSON exponent.' }
    }
    if ($script:jsonIndex -eq $numberStart) { throw 'Invalid JSON number.' }
}

function Read-JsonLiteral {
    param([string]$literalText)
    if (($script:jsonIndex + $literalText.Length) -gt $script:jsonText.Length) {
        throw 'Invalid JSON literal.'
    }
    if (-not [string]::Equals($script:jsonText.Substring($script:jsonIndex, $literalText.Length), $literalText, [StringComparison]::Ordinal)) {
        throw 'Invalid JSON literal.'
    }
    $script:jsonIndex += $literalText.Length
}

function Read-JsonObject {
    param([bool]$rootObject, [bool]$syncObject)
    $script:jsonIndex++
    Skip-JsonWhitespace
    if (($script:jsonIndex -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonIndex] -eq '}')) {
        $script:jsonIndex++
        return
    }
    while ($true) {
        Skip-JsonWhitespace
        Read-JsonString
        $propertyName = $script:decodedString
        Skip-JsonWhitespace
        if (($script:jsonIndex -ge $script:jsonText.Length) -or ($script:jsonText[$script:jsonIndex] -ne ':')) {
            throw 'Expected colon after JSON property name.'
        }
        $script:jsonIndex++
        if ($rootObject -and [string]::Equals($propertyName, 'sync', [StringComparison]::Ordinal)) {
            Read-JsonValue 1
        }
        elseif ($syncObject -and [string]::Equals($propertyName, 'enabled', [StringComparison]::Ordinal)) {
            if ($script:targetSeen) { throw 'Duplicate target property.' }
            $script:targetSeen = $true
            Read-JsonValue 2
        }
        else {
            Read-JsonValue 0
        }
        Skip-JsonWhitespace
        if ($script:jsonIndex -ge $script:jsonText.Length) { throw 'Unterminated JSON object.' }
        if ($script:jsonText[$script:jsonIndex] -eq '}') {
            $script:jsonIndex++
            return
        }
        if ($script:jsonText[$script:jsonIndex] -ne ',') { throw 'Expected comma in JSON object.' }
        $script:jsonIndex++
    }
}

function Read-JsonArray {
    $script:jsonIndex++
    Skip-JsonWhitespace
    if (($script:jsonIndex -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonIndex] -eq ']')) {
        $script:jsonIndex++
        return
    }
    while ($true) {
        Read-JsonValue 0
        Skip-JsonWhitespace
        if ($script:jsonIndex -ge $script:jsonText.Length) { throw 'Unterminated JSON array.' }
        if ($script:jsonText[$script:jsonIndex] -eq ']') {
            $script:jsonIndex++
            return
        }
        if ($script:jsonText[$script:jsonIndex] -ne ',') { throw 'Expected comma in JSON array.' }
        $script:jsonIndex++
    }
}

function Read-JsonValue {
    param([int]$context)
    Skip-JsonWhitespace
    if ($script:jsonIndex -ge $script:jsonText.Length) { throw 'Expected JSON value.' }
    $currentChar = $script:jsonText[$script:jsonIndex]
    if ($currentChar -eq '{') {
        if ($context -eq 1) { Read-JsonObject $false $true }
        else { Read-JsonObject $false $false }
        return
    }
    if (($currentChar -eq '[')) {
        Read-JsonArray
        return
    }
    if ($currentChar -eq '"') {
        Read-JsonString
        if ($context -eq 2) { $script:targetKind = 'other' }
        return
    }
    if (($currentChar -eq 't')) {
        $tokenStart = $script:jsonIndex
        Read-JsonLiteral 'true'
        if ($context -eq 2) {
            $script:targetKind = 'true'
            $script:targetStart = $tokenStart
            $script:targetEnd = $script:jsonIndex
        }
        return
    }
    if (($currentChar -eq 'f')) {
        $tokenStart = $script:jsonIndex
        Read-JsonLiteral 'false'
        if ($context -eq 2) {
            $script:targetKind = 'false'
            $script:targetStart = $tokenStart
            $script:targetEnd = $script:jsonIndex
        }
        return
    }
    if (($currentChar -eq 'n')) {
        Read-JsonLiteral 'null'
        if ($context -eq 2) { $script:targetKind = 'other' }
        return
    }
    if (($currentChar -eq '-') -or ($currentChar -match '\A[0-9]\z')) {
        Read-JsonNumber
        if ($context -eq 2) { $script:targetKind = 'other' }
        return
    }
    throw 'Invalid JSON value.'
}

try {
    if ($args.Count -ne 1) { throw 'Expected exactly one ROOT argument.' }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) { throw 'ROOT must not be empty.' }
    $rootFullPath = [IO.Path]::GetFullPath($rootArgument)
    if (-not [IO.Directory]::Exists($rootFullPath)) { throw 'ROOT is not an existing directory.' }
    $settingsPath = [IO.Path]::Combine($rootFullPath, 'settings.json')
    if (-not [IO.File]::Exists($settingsPath)) { throw 'settings.json is not an existing file.' }
    $settingsAttributes = [IO.File]::GetAttributes($settingsPath)
    if (($settingsAttributes -band [IO.FileAttributes]::Directory) -ne 0) { throw 'settings.json is not a regular file.' }
    if (($settingsAttributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Links are not accepted.' }

    $originalBytes = [IO.File]::ReadAllBytes($settingsPath)
    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    $script:jsonText = $utf8Strict.GetString($originalBytes)
    $script:jsonIndex = 0
    if (($script:jsonText.Length -gt 0) -and ($script:jsonText[0] -eq [char]0xFEFF)) { $script:jsonIndex = 1 }
    $script:targetSeen = $false
    $script:targetKind = 'missing'
    $script:targetStart = -1
    $script:targetEnd = -1
    Skip-JsonWhitespace
    if (($script:jsonIndex -ge $script:jsonText.Length) -or ($script:jsonText[$script:jsonIndex] -ne '{')) {
        throw 'The JSON root must be an object.'
    }
    Read-JsonObject $true $false
    Skip-JsonWhitespace
    if ($script:jsonIndex -ne $script:jsonText.Length) { throw 'Extra data after JSON value.' }
    if (-not $script:targetSeen) { throw 'Missing /sync/enabled.' }
    if (($script:targetKind -ne 'true') -and ($script:targetKind -ne 'false')) {
        throw '/sync/enabled must be a boolean.'
    }

    if ($script:targetKind -eq 'false') {
        $byteStart = $utf8Strict.GetByteCount($script:jsonText.Substring(0, $script:targetStart))
        $newBytes = New-Object byte[] ($originalBytes.Length - 1)
        if ($byteStart -gt 0) { [Array]::Copy($originalBytes, 0, $newBytes, 0, $byteStart) }
        $trueBytes = [byte[]](0x74, 0x72, 0x75, 0x65)
        [Array]::Copy($trueBytes, 0, $newBytes, $byteStart, $trueBytes.Length)
        $tailStart = $byteStart + 5
        $tailLength = $originalBytes.Length - $tailStart
        if ($tailLength -gt 0) { [Array]::Copy($originalBytes, $tailStart, $newBytes, $byteStart + 4, $tailLength) }
        [IO.File]::WriteAllBytes($settingsPath, $newBytes)
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
