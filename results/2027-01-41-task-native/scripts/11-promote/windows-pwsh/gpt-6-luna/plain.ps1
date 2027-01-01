$ErrorActionPreference = 'Stop'

function New-JsonNode {
    param([string]$Kind, [object]$Data)
    return [pscustomobject]@{ Kind = $Kind; Data = $Data }
}

function Skip-JsonWhitespace {
    while ($script:jsonPos -lt $script:jsonText.Length) {
        $whiteCode = [int]$script:jsonText[$script:jsonPos]
        if (($whiteCode -eq 32) -or ($whiteCode -eq 9) -or ($whiteCode -eq 10) -or ($whiteCode -eq 13)) {
            $script:jsonPos++
        } else {
            break
        }
    }
}

function Read-JsonString {
    if (($script:jsonPos -ge $script:jsonText.Length) -or ($script:jsonText[$script:jsonPos] -ne [char]'"')) {
        throw 'Expected a JSON string.'
    }
    $rawStart = $script:jsonPos
    $script:jsonPos++
    $builder = New-Object System.Text.StringBuilder
    while ($script:jsonPos -lt $script:jsonText.Length) {
        $charValue = $script:jsonText[$script:jsonPos]
        $script:jsonPos++
        if ($charValue -eq [char]'"') {
            return [pscustomobject]@{
                Text = $builder.ToString()
                Raw = $script:jsonText.Substring($rawStart, $script:jsonPos - $rawStart)
            }
        }
        if ($charValue -eq [char]'\') {
            if ($script:jsonPos -ge $script:jsonText.Length) { throw 'Incomplete JSON escape.' }
            $escapeChar = $script:jsonText[$script:jsonPos]
            $script:jsonPos++
            switch ([int]$escapeChar) {
                34 { $null = $builder.Append([char]34) }
                92 { $null = $builder.Append([char]92) }
                47 { $null = $builder.Append([char]47) }
                98 { $null = $builder.Append([char]8) }
                102 { $null = $builder.Append([char]12) }
                110 { $null = $builder.Append([char]10) }
                114 { $null = $builder.Append([char]13) }
                116 { $null = $builder.Append([char]9) }
                117 {
                    if (($script:jsonPos + 4) -gt $script:jsonText.Length) { throw 'Incomplete Unicode escape.' }
                    $hexText = $script:jsonText.Substring($script:jsonPos, 4)
                    if ($hexText -notmatch '\A[0-9a-fA-F]{4}\z') { throw 'Invalid Unicode escape.' }
                    $null = $builder.Append([char][Convert]::ToInt32($hexText, 16))
                    $script:jsonPos += 4
                }
                default { throw 'Invalid JSON escape.' }
            }
        } else {
            if ([int]$charValue -lt 32) { throw 'Unescaped control character in JSON string.' }
            $null = $builder.Append($charValue)
        }
    }
    throw 'Unterminated JSON string.'
}

function Read-JsonValue {
    param([int]$Depth)
    if ($Depth -gt 256) { throw 'JSON nesting is too deep.' }
    Skip-JsonWhitespace
    if ($script:jsonPos -ge $script:jsonText.Length) { throw 'Unexpected end of JSON.' }
    $valueChar = $script:jsonText[$script:jsonPos]

    if ($valueChar -eq [char]'{') {
        $script:jsonPos++
        $entryList = New-Object 'System.Collections.Generic.List[object]'
        $entryMap = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)
        Skip-JsonWhitespace
        if (($script:jsonPos -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonPos] -eq [char]'}')) {
            $script:jsonPos++
            return (New-JsonNode 'Object' ([pscustomobject]@{ Entries = $entryList; Map = $entryMap }))
        }
        while ($true) {
            Skip-JsonWhitespace
            $keyValue = Read-JsonString
            if ($entryMap.ContainsKey($keyValue.Text)) { throw 'Duplicate JSON object key.' }
            Skip-JsonWhitespace
            if (($script:jsonPos -ge $script:jsonText.Length) -or ($script:jsonText[$script:jsonPos] -ne [char]':')) { throw 'Expected colon after JSON object key.' }
            $script:jsonPos++
            $childNode = Read-JsonValue ($Depth + 1)
            $newEntry = [pscustomobject]@{ Key = $keyValue.Text; RawKey = $keyValue.Raw; Value = $childNode }
            $entryList.Add($newEntry)
            $entryMap.Add($keyValue.Text, $newEntry)
            Skip-JsonWhitespace
            if ($script:jsonPos -ge $script:jsonText.Length) { throw 'Unterminated JSON object.' }
            if ($script:jsonText[$script:jsonPos] -eq [char]'}') {
                $script:jsonPos++
                break
            }
            if ($script:jsonText[$script:jsonPos] -ne [char]',') { throw 'Expected comma in JSON object.' }
            $script:jsonPos++
        }
        return (New-JsonNode 'Object' ([pscustomobject]@{ Entries = $entryList; Map = $entryMap }))
    }

    if ($valueChar -eq [char]'[') {
        $script:jsonPos++
        $arrayValues = New-Object 'System.Collections.Generic.List[object]'
        Skip-JsonWhitespace
        if (($script:jsonPos -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonPos] -eq [char]']')) {
            $script:jsonPos++
            return (New-JsonNode 'Array' $arrayValues)
        }
        while ($true) {
            $childNode = Read-JsonValue ($Depth + 1)
            $arrayValues.Add($childNode)
            Skip-JsonWhitespace
            if ($script:jsonPos -ge $script:jsonText.Length) { throw 'Unterminated JSON array.' }
            if ($script:jsonText[$script:jsonPos] -eq [char]']') {
                $script:jsonPos++
                break
            }
            if ($script:jsonText[$script:jsonPos] -ne [char]',') { throw 'Expected comma in JSON array.' }
            $script:jsonPos++
        }
        return (New-JsonNode 'Array' $arrayValues)
    }

    if ($valueChar -eq [char]'"') {
        $stringValue = Read-JsonString
        return (New-JsonNode 'String' $stringValue.Text)
    }
    if ($valueChar -eq [char]'t') {
        if (($script:jsonPos + 4) -le $script:jsonText.Length -and $script:jsonText.Substring($script:jsonPos, 4) -ceq 'true') {
            $script:jsonPos += 4
            return (New-JsonNode 'Boolean' $true)
        }
        throw 'Invalid JSON literal.'
    }
    if ($valueChar -eq [char]'f') {
        if (($script:jsonPos + 5) -le $script:jsonText.Length -and $script:jsonText.Substring($script:jsonPos, 5) -ceq 'false') {
            $script:jsonPos += 5
            return (New-JsonNode 'Boolean' $false)
        }
        throw 'Invalid JSON literal.'
    }
    if ($valueChar -eq [char]'n') {
        if (($script:jsonPos + 4) -le $script:jsonText.Length -and $script:jsonText.Substring($script:jsonPos, 4) -ceq 'null') {
            $script:jsonPos += 4
            return (New-JsonNode 'Null' $null)
        }
        throw 'Invalid JSON literal.'
    }
    $remainingText = $script:jsonText.Substring($script:jsonPos)
    $numberMatch = [regex]::Match($remainingText, '\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')
    if ($numberMatch.Success) {
        $script:jsonPos += $numberMatch.Length
        return (New-JsonNode 'Number' $numberMatch.Value)
    }
    throw 'Invalid JSON value.'
}

function ConvertTo-JsonString {
    param([string]$Text)
    $builder = New-Object System.Text.StringBuilder
    $null = $builder.Append([char]34)
    for ($charIndex = 0; $charIndex -lt $Text.Length; $charIndex++) {
        $charValue = $Text[$charIndex]
        $codeValue = [int]$charValue
        switch ($codeValue) {
            34 { $null = $builder.Append('\"') }
            92 { $null = $builder.Append('\\') }
            8 { $null = $builder.Append('\b') }
            9 { $null = $builder.Append('\t') }
            10 { $null = $builder.Append('\n') }
            12 { $null = $builder.Append('\f') }
            13 { $null = $builder.Append('\r') }
            default {
                if ($codeValue -lt 32) {
                    $hexValue = $codeValue.ToString('x4', [Globalization.CultureInfo]::InvariantCulture)
                    $null = $builder.Append('\u').Append($hexValue)
                } elseif ([char]::IsHighSurrogate($charValue)) {
                    if (($charIndex + 1) -lt $Text.Length -and [char]::IsLowSurrogate($Text[$charIndex + 1])) {
                        $null = $builder.Append($charValue)
                        $charIndex++
                        $null = $builder.Append($Text[$charIndex])
                    } else {
                        $hexValue = $codeValue.ToString('x4', [Globalization.CultureInfo]::InvariantCulture)
                        $null = $builder.Append('\u').Append($hexValue)
                    }
                } elseif ([char]::IsLowSurrogate($charValue)) {
                    $hexValue = $codeValue.ToString('x4', [Globalization.CultureInfo]::InvariantCulture)
                    $null = $builder.Append('\u').Append($hexValue)
                } else {
                    $null = $builder.Append($charValue)
                }
            }
        }
    }
    $null = $builder.Append([char]34)
    return $builder.ToString()
}

function ConvertFrom-JsonNodeToText {
    param([object]$Node)
    switch -CaseSensitive ($Node.Kind) {
        'Object' {
            $builder = New-Object System.Text.StringBuilder
            $null = $builder.Append('{')
            for ($entryIndex = 0; $entryIndex -lt $Node.Data.Entries.Count; $entryIndex++) {
                if ($entryIndex -gt 0) { $null = $builder.Append(',') }
                $entryItem = $Node.Data.Entries[$entryIndex]
                $null = $builder.Append($entryItem.RawKey).Append(':')
                $null = $builder.Append((ConvertFrom-JsonNodeToText $entryItem.Value))
            }
            $null = $builder.Append('}')
            return $builder.ToString()
        }
        'Array' {
            $builder = New-Object System.Text.StringBuilder
            $null = $builder.Append('[')
            for ($arrayIndex = 0; $arrayIndex -lt $Node.Data.Count; $arrayIndex++) {
                if ($arrayIndex -gt 0) { $null = $builder.Append(',') }
                $null = $builder.Append((ConvertFrom-JsonNodeToText $Node.Data[$arrayIndex]))
            }
            $null = $builder.Append(']')
            return $builder.ToString()
        }
        'String' { return (ConvertTo-JsonString ([string]$Node.Data)) }
        'Number' { return [string]$Node.Data }
        'Boolean' { if ($Node.Data) { return 'true' } else { return 'false' } }
        'Null' { return 'null' }
        default { throw 'Internal JSON node error.' }
    }
}

try {
    if ($args.Count -ne 1) { throw 'Expected exactly one positional ROOT argument.' }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) { throw 'ROOT must not be empty.' }
    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) { throw 'ROOT is not an existing directory.' }
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'ROOT must not be a link.' }

    $ticketPath = [System.IO.Path]::Combine($rootPath, 'ticket.json')
    if (-not [System.IO.File]::Exists($ticketPath)) { throw 'ticket.json is missing or is not a regular file.' }
    $ticketAttributes = [System.IO.File]::GetAttributes($ticketPath)
    if ((($ticketAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) -or (($ticketAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ticket.json must be a regular file.'
    }

    $inputBytes = [System.IO.File]::ReadAllBytes($ticketPath)
    $hasBom = ($inputBytes.Length -ge 3) -and ($inputBytes[0] -eq 239) -and ($inputBytes[1] -eq 187) -and ($inputBytes[2] -eq 191)
    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    $jsonText = $utf8Strict.GetString($inputBytes)
    if ($hasBom) { $jsonText = $jsonText.Substring(1) }
    $script:jsonText = $jsonText
    $script:jsonPos = 0
    $rootNode = Read-JsonValue 0
    Skip-JsonWhitespace
    if ($script:jsonPos -ne $script:jsonText.Length) { throw 'Trailing data after JSON value.' }

    if ($rootNode.Kind -cne 'Object') { throw 'The JSON top level must be an object.' }
    $rootMap = $rootNode.Data.Map
    if (-not $rootMap.ContainsKey('approved')) { throw 'approved is missing.' }
    $approvedNode = $rootMap['approved'].Value
    if (($approvedNode.Kind -cne 'Boolean') -or (-not $approvedNode.Data)) { throw 'approved must be boolean true.' }
    if (-not $rootMap.ContainsKey('state')) { throw 'state is missing.' }
    $stateNode = $rootMap['state'].Value
    if (($stateNode.Kind -cne 'String') -or ([string]$stateNode.Data -cne 'ready')) { throw 'state must equal the string ready.' }
    if (-not $rootMap.ContainsKey('history')) { throw 'history is missing.' }
    $historyNode = $rootMap['history'].Value
    if ($historyNode.Kind -cne 'Array') { throw 'history must be an array.' }

    $stateNode.Data = 'active'
    if ($rootMap.ContainsKey('draft')) {
        $draftEntry = $rootMap['draft']
        $null = $rootNode.Data.Entries.Remove($draftEntry)
        $null = $rootMap.Remove('draft')
    }
    $historyNode.Data.Add((New-JsonNode 'String' 'active'))

    $outputText = ConvertFrom-JsonNodeToText $rootNode
    $outputBytesBody = $utf8Strict.GetBytes($outputText)
    if ($hasBom) {
        $outputBytes = New-Object byte[] ($outputBytesBody.Length + 3)
        $outputBytes[0] = 239
        $outputBytes[1] = 187
        $outputBytes[2] = 191
        [System.Buffer]::BlockCopy($outputBytesBody, 0, $outputBytes, 3, $outputBytesBody.Length)
    } else {
        $outputBytes = $outputBytesBody
    }

    $temporaryPath = [System.IO.Path]::Combine($rootPath, ('.ticket-' + [Guid]::NewGuid().ToString('N') + '.tmp'))
    $backupPath = [System.IO.Path]::Combine($rootPath, ('.ticket-' + [Guid]::NewGuid().ToString('N') + '.bak'))
    $temporaryCreated = $false
    $replacementDone = $false
    try {
        $outputStream = [System.IO.File]::Open($temporaryPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $temporaryCreated = $true
        try {
            $outputStream.Write($outputBytes, 0, $outputBytes.Length)
            $outputStream.Flush($true)
        } finally {
            $outputStream.Dispose()
        }
        [System.IO.File]::Replace($temporaryPath, $ticketPath, $backupPath)
        $temporaryCreated = $false
        $replacementDone = $true
    } finally {
        if ($temporaryCreated -and [System.IO.File]::Exists($temporaryPath)) {
            try { [System.IO.File]::Delete($temporaryPath) } catch { }
        }
        if ($replacementDone -and [System.IO.File]::Exists($backupPath)) {
            [System.IO.File]::Delete($backupPath)
        }
    }
    exit 0
} catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
