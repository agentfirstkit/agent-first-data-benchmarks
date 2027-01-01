# Standalone Windows PowerShell 5.1 script.
# ROOT is read from $args so a leading dash is treated as part of the path.

$script:JsonText = $null
$script:JsonPos = 0

function Skip-JsonWhitespace {
    while ($script:JsonPos -lt $script:JsonText.Length) {
        $spaceChar = $script:JsonText[$script:JsonPos]
        if ($spaceChar -eq [char]0x20 -or $spaceChar -eq [char]0x09 -or
            $spaceChar -eq [char]0x0A -or $spaceChar -eq [char]0x0D) {
            $script:JsonPos++
        } else {
            break
        }
    }
}

function Parse-JsonString {
    if ($script:JsonPos -ge $script:JsonText.Length -or $script:JsonText[$script:JsonPos] -ne '"') {
        throw 'Expected JSON string.'
    }
    $tokenStart = $script:JsonPos
    $script:JsonPos++
    $builder = New-Object System.Text.StringBuilder

    while ($script:JsonPos -lt $script:JsonText.Length) {
        $currentChar = $script:JsonText[$script:JsonPos]
        $currentCode = [int]$currentChar
        if ($currentChar -eq '"') {
            $script:JsonPos++
            return [pscustomobject]@{
                Value = $builder.ToString()
                Start = $tokenStart
                End = $script:JsonPos
            }
        }
        if ($currentChar -eq '\') {
            $script:JsonPos++
            if ($script:JsonPos -ge $script:JsonText.Length) { throw 'Incomplete JSON escape.' }
            $escapeChar = $script:JsonText[$script:JsonPos]
            $script:JsonPos++
            switch ([int]$escapeChar) {
                34  { [void]$builder.Append([char]34) }
                92  { [void]$builder.Append([char]92) }
                47  { [void]$builder.Append([char]47) }
                98  { [void]$builder.Append([char]8) }
                102 { [void]$builder.Append([char]12) }
                110 { [void]$builder.Append([char]10) }
                114 { [void]$builder.Append([char]13) }
                116 { [void]$builder.Append([char]9) }
                117 {
                    if ($script:JsonPos + 4 -gt $script:JsonText.Length) { throw 'Incomplete Unicode escape.' }
                    $hexText = $script:JsonText.Substring($script:JsonPos, 4)
                    if ($hexText -notmatch '\A[0-9A-Fa-f]{4}\z') { throw 'Invalid Unicode escape.' }
                    $codeUnit = [Convert]::ToInt32($hexText, 16)
                    $script:JsonPos += 4
                    if ($codeUnit -ge 0xD800 -and $codeUnit -le 0xDBFF) {
                        if ($script:JsonPos + 6 -gt $script:JsonText.Length -or
                            $script:JsonText[$script:JsonPos] -ne '\' -or
                            $script:JsonText[$script:JsonPos + 1] -ne 'u') { throw 'Unpaired Unicode surrogate.' }
                        $lowHex = $script:JsonText.Substring($script:JsonPos + 2, 4)
                        if ($lowHex -notmatch '\A[0-9A-Fa-f]{4}\z') { throw 'Invalid Unicode escape.' }
                        $lowUnit = [Convert]::ToInt32($lowHex, 16)
                        if ($lowUnit -lt 0xDC00 -or $lowUnit -gt 0xDFFF) { throw 'Unpaired Unicode surrogate.' }
                        [void]$builder.Append([char]$codeUnit)
                        [void]$builder.Append([char]$lowUnit)
                        $script:JsonPos += 6
                    } elseif ($codeUnit -ge 0xDC00 -and $codeUnit -le 0xDFFF) {
                        throw 'Unpaired Unicode surrogate.'
                    } else {
                        [void]$builder.Append([char]$codeUnit)
                    }
                }
                default { throw 'Invalid JSON escape.' }
            }
            continue
        }
        if ($currentCode -lt 0x20) { throw 'Control character in JSON string.' }
        if ($currentCode -ge 0xD800 -and $currentCode -le 0xDBFF) {
            if ($script:JsonPos + 1 -ge $script:JsonText.Length) { throw 'Unpaired Unicode surrogate.' }
            $lowChar = $script:JsonText[$script:JsonPos + 1]
            $lowCode = [int]$lowChar
            if ($lowCode -lt 0xDC00 -or $lowCode -gt 0xDFFF) { throw 'Unpaired Unicode surrogate.' }
            [void]$builder.Append($currentChar)
            [void]$builder.Append($lowChar)
            $script:JsonPos += 2
            continue
        }
        if ($currentCode -ge 0xDC00 -and $currentCode -le 0xDFFF) { throw 'Unpaired Unicode surrogate.' }
        [void]$builder.Append($currentChar)
        $script:JsonPos++
    }
    throw 'Unterminated JSON string.'
}

function Parse-JsonValue {
    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonText.Length) { throw 'Expected JSON value.' }
    $valueStart = $script:JsonPos
    $currentChar = $script:JsonText[$script:JsonPos]

    if ($currentChar -eq '"') {
        $stringResult = Parse-JsonString
        return [pscustomobject]@{ Kind = 'string'; Value = $stringResult.Value; Start = $stringResult.Start; End = $stringResult.End; Raw = $null }
    }
    if ($currentChar -eq '{') {
        $script:JsonPos++
        $members = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
        Skip-JsonWhitespace
        if ($script:JsonPos -lt $script:JsonText.Length -and $script:JsonText[$script:JsonPos] -eq '}') {
            $script:JsonPos++
            return [pscustomobject]@{ Kind = 'object'; Value = $members; Start = $valueStart; End = $script:JsonPos; Raw = $null }
        }
        while ($true) {
            Skip-JsonWhitespace
            $keyResult = Parse-JsonString
            $keyText = [string]$keyResult.Value
            if ($members.ContainsKey($keyText)) { throw 'Duplicate JSON object key.' }
            Skip-JsonWhitespace
            if ($script:JsonPos -ge $script:JsonText.Length -or $script:JsonText[$script:JsonPos] -ne ':') { throw 'Expected colon in JSON object.' }
            $script:JsonPos++
            $memberValue = Parse-JsonValue
            $members.Add($keyText, $memberValue)
            Skip-JsonWhitespace
            if ($script:JsonPos -ge $script:JsonText.Length) { throw 'Unterminated JSON object.' }
            if ($script:JsonText[$script:JsonPos] -eq '}') {
                $script:JsonPos++
                break
            }
            if ($script:JsonText[$script:JsonPos] -ne ',') { throw 'Expected comma in JSON object.' }
            $script:JsonPos++
        }
        return [pscustomobject]@{ Kind = 'object'; Value = $members; Start = $valueStart; End = $script:JsonPos; Raw = $null }
    }
    if ($currentChar -eq '[') {
        $script:JsonPos++
        $elements = [System.Collections.Generic.List[object]]::new()
        Skip-JsonWhitespace
        if ($script:JsonPos -lt $script:JsonText.Length -and $script:JsonText[$script:JsonPos] -eq ']') {
            $script:JsonPos++
            return [pscustomobject]@{ Kind = 'array'; Value = $elements; Start = $valueStart; End = $script:JsonPos; Raw = $null }
        }
        while ($true) {
            $elements.Add((Parse-JsonValue))
            Skip-JsonWhitespace
            if ($script:JsonPos -ge $script:JsonText.Length) { throw 'Unterminated JSON array.' }
            if ($script:JsonText[$script:JsonPos] -eq ']') {
                $script:JsonPos++
                break
            }
            if ($script:JsonText[$script:JsonPos] -ne ',') { throw 'Expected comma in JSON array.' }
            $script:JsonPos++
        }
        return [pscustomobject]@{ Kind = 'array'; Value = $elements; Start = $valueStart; End = $script:JsonPos; Raw = $null }
    }

    if ($currentChar -eq 't' -or $currentChar -eq 'f' -or $currentChar -eq 'n') {
        if ($currentChar -eq 't') { $literalText = 'true'; $literalKind = 'boolean'; $literalValue = $true }
        elseif ($currentChar -eq 'f') { $literalText = 'false'; $literalKind = 'boolean'; $literalValue = $false }
        else { $literalText = 'null'; $literalKind = 'null'; $literalValue = $null }
        if ($script:JsonPos + $literalText.Length -gt $script:JsonText.Length -or
            [string]::CompareOrdinal($script:JsonText, $script:JsonPos, $literalText, 0, $literalText.Length) -ne 0) { throw 'Invalid JSON literal.' }
        $script:JsonPos += $literalText.Length
        return [pscustomobject]@{ Kind = $literalKind; Value = $literalValue; Start = $valueStart; End = $script:JsonPos; Raw = $literalText }
    }

    if ($currentChar -eq '-' -or ([int]$currentChar -ge 48 -and [int]$currentChar -le 57)) {
        if ($script:JsonText[$script:JsonPos] -eq '-') {
            $script:JsonPos++
            if ($script:JsonPos -ge $script:JsonText.Length) { throw 'Invalid JSON number.' }
        }
        if ($script:JsonText[$script:JsonPos] -eq '0') {
            $script:JsonPos++
        } elseif ([int]$script:JsonText[$script:JsonPos] -ge 49 -and [int]$script:JsonText[$script:JsonPos] -le 57) {
            while ($script:JsonPos -lt $script:JsonText.Length -and [int]$script:JsonText[$script:JsonPos] -ge 48 -and [int]$script:JsonText[$script:JsonPos] -le 57) { $script:JsonPos++ }
        } else {
            throw 'Invalid JSON number.'
        }
        if ($script:JsonPos -lt $script:JsonText.Length -and $script:JsonText[$script:JsonPos] -eq '.') {
            $script:JsonPos++
            if ($script:JsonPos -ge $script:JsonText.Length -or [int]$script:JsonText[$script:JsonPos] -lt 48 -or [int]$script:JsonText[$script:JsonPos] -gt 57) { throw 'Invalid JSON fraction.' }
            while ($script:JsonPos -lt $script:JsonText.Length -and [int]$script:JsonText[$script:JsonPos] -ge 48 -and [int]$script:JsonText[$script:JsonPos] -le 57) { $script:JsonPos++ }
        }
        if ($script:JsonPos -lt $script:JsonText.Length -and ($script:JsonText[$script:JsonPos] -eq 'e' -or $script:JsonText[$script:JsonPos] -eq 'E')) {
            $script:JsonPos++
            if ($script:JsonPos -lt $script:JsonText.Length -and ($script:JsonText[$script:JsonPos] -eq '+' -or $script:JsonText[$script:JsonPos] -eq '-')) { $script:JsonPos++ }
            if ($script:JsonPos -ge $script:JsonText.Length -or [int]$script:JsonText[$script:JsonPos] -lt 48 -or [int]$script:JsonText[$script:JsonPos] -gt 57) { throw 'Invalid JSON exponent.' }
            while ($script:JsonPos -lt $script:JsonText.Length -and [int]$script:JsonText[$script:JsonPos] -ge 48 -and [int]$script:JsonText[$script:JsonPos] -le 57) { $script:JsonPos++ }
        }
        $numberRaw = $script:JsonText.Substring($valueStart, $script:JsonPos - $valueStart)
        return [pscustomobject]@{ Kind = 'number'; Value = $null; Start = $valueStart; End = $script:JsonPos; Raw = $numberRaw }
    }
    throw 'Invalid JSON value.'
}

function Read-JsonDocument([byte[]]$fileBytes) {
    $script:JsonText = $script:Utf8Strict.GetString($fileBytes)
    $script:JsonPos = 0
    $rootValue = Parse-JsonValue
    Skip-JsonWhitespace
    if ($script:JsonPos -ne $script:JsonText.Length) { throw 'Extra data after JSON value.' }
    return $rootValue
}

function Get-RequiredMember($objectValue, [string]$memberName) {
    if ($objectValue.Kind -ne 'object' -or -not $objectValue.Value.ContainsKey($memberName)) {
        throw "Missing required JSON member '$memberName'."
    }
    return $objectValue.Value[$memberName]
}

function Convert-RequiredInteger($memberValue, [string]$memberName) {
    if ($memberValue.Kind -ne 'number' -or $memberValue.Raw -cnotmatch '\A(?:0|[1-9][0-9]{0,3})\z') {
        throw "JSON member '$memberName' must be an integer from 0 through 9999."
    }
    return [int]::Parse($memberValue.Raw, [System.Globalization.CultureInfo]::InvariantCulture)
}

try {
    if ($args.Count -lt 1) { throw 'ROOT argument is required.' }
    $rootArgument = [string]$args[0]
    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) { throw 'ROOT is not an existing directory.' }
    $queuePath = [System.IO.Path]::Combine($rootPath, 'queue.json')
    $loadsPath = [System.IO.Path]::Combine($rootPath, 'loads.json')
    $script:Utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)

    $queueBytes = [System.IO.File]::ReadAllBytes($queuePath)
    $queueDocument = Read-JsonDocument $queueBytes
    if ($queueDocument.Kind -ne 'object') { throw 'queue.json must contain a JSON object.' }
    $stateMember = Get-RequiredMember $queueDocument 'state'
    if ($stateMember.Kind -ne 'string') { throw 'queue.json state must be a string.' }
    $oldState = [string]$stateMember.Value
    if ($oldState -ceq 'closed') { exit 0 }
    if ($oldState -cne 'open' -and $oldState -cne 'full') { throw 'queue.json state must be open, full, or closed.' }

    $loadsBytes = [System.IO.File]::ReadAllBytes($loadsPath)
    $loadsDocument = Read-JsonDocument $loadsBytes
    if ($loadsDocument.Kind -ne 'object') { throw 'loads.json must contain a JSON object.' }
    $leftValue = Convert-RequiredInteger (Get-RequiredMember $loadsDocument 'left') 'left'
    $rightValue = Convert-RequiredInteger (Get-RequiredMember $loadsDocument 'right') 'right'
    $limitValue = Convert-RequiredInteger (Get-RequiredMember $loadsDocument 'limit') 'limit'
    $newState = if (($leftValue + $rightValue) -ge $limitValue) { 'full' } else { 'open' }

    if ($newState -ceq $oldState) { exit 0 }

    $tokenStartByte = $script:Utf8Strict.GetByteCount($script:JsonText.Substring(0, $stateMember.Start))
    $tokenLengthByte = $script:Utf8Strict.GetByteCount($script:JsonText.Substring($stateMember.Start, $stateMember.End - $stateMember.Start))
    $newToken = [System.Text.Encoding]::ASCII.GetBytes('"' + $newState + '"')
    $updatedQueueBytes = New-Object byte[] ($queueBytes.Length - $tokenLengthByte + $newToken.Length)
    if ($tokenStartByte -gt 0) { [System.Buffer]::BlockCopy($queueBytes, 0, $updatedQueueBytes, 0, $tokenStartByte) }
    [System.Buffer]::BlockCopy($newToken, 0, $updatedQueueBytes, $tokenStartByte, $newToken.Length)
    $suffixLength = $queueBytes.Length - $tokenStartByte - $tokenLengthByte
    if ($suffixLength -gt 0) {
        [System.Buffer]::BlockCopy($queueBytes, $tokenStartByte + $tokenLengthByte, $updatedQueueBytes, $tokenStartByte + $newToken.Length, $suffixLength)
    }

    $queueStream = New-Object System.IO.FileStream($queuePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::Read)
    try {
        if ($queueStream.Length -ne $queueBytes.Length) { throw 'queue.json changed before update.' }
        $currentQueueBytes = New-Object byte[] $queueBytes.Length
        $readTotal = 0
        while ($readTotal -lt $currentQueueBytes.Length) {
            $readCount = $queueStream.Read($currentQueueBytes, $readTotal, $currentQueueBytes.Length - $readTotal)
            if ($readCount -le 0) { throw 'queue.json changed before update.' }
            $readTotal += $readCount
        }
        for ($byteIndex = 0; $byteIndex -lt $queueBytes.Length; $byteIndex++) {
            if ($currentQueueBytes[$byteIndex] -ne $queueBytes[$byteIndex]) { throw 'queue.json changed before update.' }
        }
        $queueStream.Position = 0
        $queueStream.Write($updatedQueueBytes, 0, $updatedQueueBytes.Length)
        $queueStream.SetLength($updatedQueueBytes.Length)
        $queueStream.Flush($true)
    } finally {
        $queueStream.Dispose()
    }
    exit 0
} catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
