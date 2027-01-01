$ErrorActionPreference = 'Stop'

function Skip-JsonWhitespace {
    while ($script:JsonIndex -lt $script:JsonText.Length) {
        $spaceChar = $script:JsonText[$script:JsonIndex]
        if ($spaceChar -eq ' ' -or $spaceChar -eq "`t" -or $spaceChar -eq "`r" -or $spaceChar -eq "`n") {
            $script:JsonIndex++
        }
        else {
            break
        }
    }
}

function Read-JsonString {
    $stringStart = $script:JsonIndex
    if ($script:JsonIndex -ge $script:JsonText.Length -or $script:JsonText[$script:JsonIndex] -ne '"') {
        throw 'Malformed JSON string.'
    }
    $script:JsonIndex++
    $decoded = New-Object System.Text.StringBuilder
    while ($script:JsonIndex -lt $script:JsonText.Length) {
        $currentChar = $script:JsonText[$script:JsonIndex]
        $script:JsonIndex++
        if ($currentChar -eq '"') {
            return [pscustomobject]@{ Value = $decoded.ToString(); Start = $stringStart; End = $script:JsonIndex }
        }
        if ([int][char]$currentChar -lt 0x20) {
            throw 'Malformed JSON string.'
        }
        if ($currentChar -ne '\') {
            [void]$decoded.Append($currentChar)
            continue
        }
        if ($script:JsonIndex -ge $script:JsonText.Length) {
            throw 'Malformed JSON escape.'
        }
        $escapeChar = $script:JsonText[$script:JsonIndex]
        $script:JsonIndex++
        switch ($escapeChar) {
            '"' { [void]$decoded.Append('"') }
            '\' { [void]$decoded.Append('\') }
            '/' { [void]$decoded.Append('/') }
            'b' { [void]$decoded.Append([char]8) }
            'f' { [void]$decoded.Append([char]12) }
            'n' { [void]$decoded.Append("`n") }
            'r' { [void]$decoded.Append("`r") }
            't' { [void]$decoded.Append("`t") }
            'u' {
                if ($script:JsonIndex + 4 -gt $script:JsonText.Length) { throw 'Malformed JSON Unicode escape.' }
                $hexPart = $script:JsonText.Substring($script:JsonIndex, 4)
                if ($hexPart -notmatch '\A[0-9a-fA-F]{4}\z') { throw 'Malformed JSON Unicode escape.' }
                $codeUnit = [Convert]::ToInt32($hexPart, 16)
                [void]$decoded.Append([char]$codeUnit)
                $script:JsonIndex += 4
            }
            default { throw 'Malformed JSON escape.' }
        }
    }
    throw 'Unterminated JSON string.'
}

function Read-JsonValue {
    Skip-JsonWhitespace
    if ($script:JsonIndex -ge $script:JsonText.Length) { throw 'Missing JSON value.' }
    $valueStart = $script:JsonIndex
    $valueChar = $script:JsonText[$script:JsonIndex]

    if ($valueChar -eq '"') {
        $stringToken = Read-JsonString
        return [pscustomobject]@{ Kind = 'String'; Value = $stringToken.Value; Start = $stringToken.Start; End = $stringToken.End }
    }
    if ($valueChar -eq '{') {
        $script:JsonIndex++
        Skip-JsonWhitespace
        $members = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)
        if ($script:JsonIndex -lt $script:JsonText.Length -and $script:JsonText[$script:JsonIndex] -eq '}') {
            $script:JsonIndex++
            return [pscustomobject]@{ Kind = 'Object'; Value = $null; Map = $members; Start = $valueStart; End = $script:JsonIndex }
        }
        while ($true) {
            Skip-JsonWhitespace
            $keyToken = Read-JsonString
            if ($members.ContainsKey($keyToken.Value)) { throw 'Duplicate JSON object key.' }
            Skip-JsonWhitespace
            if ($script:JsonIndex -ge $script:JsonText.Length -or $script:JsonText[$script:JsonIndex] -ne ':') { throw 'Malformed JSON object.' }
            $script:JsonIndex++
            $memberValue = Read-JsonValue
            $members.Add($keyToken.Value, $memberValue)
            Skip-JsonWhitespace
            if ($script:JsonIndex -ge $script:JsonText.Length) { throw 'Unterminated JSON object.' }
            if ($script:JsonText[$script:JsonIndex] -eq '}') {
                $script:JsonIndex++
                break
            }
            if ($script:JsonText[$script:JsonIndex] -ne ',') { throw 'Malformed JSON object.' }
            $script:JsonIndex++
        }
        return [pscustomobject]@{ Kind = 'Object'; Value = $null; Map = $members; Start = $valueStart; End = $script:JsonIndex }
    }
    if ($valueChar -eq '[') {
        $script:JsonIndex++
        Skip-JsonWhitespace
        $items = New-Object 'System.Collections.Generic.List[object]'
        if ($script:JsonIndex -lt $script:JsonText.Length -and $script:JsonText[$script:JsonIndex] -eq ']') {
            $script:JsonIndex++
            return [pscustomobject]@{ Kind = 'Array'; Value = $null; Items = $items; Start = $valueStart; End = $script:JsonIndex }
        }
        while ($true) {
            $items.Add((Read-JsonValue))
            Skip-JsonWhitespace
            if ($script:JsonIndex -ge $script:JsonText.Length) { throw 'Unterminated JSON array.' }
            if ($script:JsonText[$script:JsonIndex] -eq ']') {
                $script:JsonIndex++
                break
            }
            if ($script:JsonText[$script:JsonIndex] -ne ',') { throw 'Malformed JSON array.' }
            $script:JsonIndex++
        }
        return [pscustomobject]@{ Kind = 'Array'; Value = $null; Items = $items; Start = $valueStart; End = $script:JsonIndex }
    }
    if ($valueChar -eq 't' -and $script:JsonText.Substring($script:JsonIndex).StartsWith('true', [StringComparison]::Ordinal)) {
        $script:JsonIndex += 4
        return [pscustomobject]@{ Kind = 'Boolean'; Value = $true; Start = $valueStart; End = $script:JsonIndex }
    }
    if ($valueChar -eq 'f' -and $script:JsonText.Substring($script:JsonIndex).StartsWith('false', [StringComparison]::Ordinal)) {
        $script:JsonIndex += 5
        return [pscustomobject]@{ Kind = 'Boolean'; Value = $false; Start = $valueStart; End = $script:JsonIndex }
    }
    if ($valueChar -eq 'n' -and $script:JsonText.Substring($script:JsonIndex).StartsWith('null', [StringComparison]::Ordinal)) {
        $script:JsonIndex += 4
        return [pscustomobject]@{ Kind = 'Null'; Value = $null; Start = $valueStart; End = $script:JsonIndex }
    }
    $remainingText = $script:JsonText.Substring($script:JsonIndex)
    $numberMatch = [regex]::Match($remainingText, '\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')
    if ($numberMatch.Success) {
        $script:JsonIndex += $numberMatch.Length
        return [pscustomobject]@{ Kind = 'Number'; Value = $null; Start = $valueStart; End = $script:JsonIndex }
    }
    throw 'Malformed JSON value.'
}

function Read-JsonDocument {
    param([string]$Text)
    $script:JsonText = $Text
    $script:JsonIndex = 0
    if ($script:JsonText.Length -gt 0 -and [int][char]$script:JsonText[0] -eq 0xFEFF) { $script:JsonIndex++ }
    $documentNode = Read-JsonValue
    Skip-JsonWhitespace
    if ($script:JsonIndex -ne $script:JsonText.Length) { throw 'Extra data after JSON value.' }
    return $documentNode
}

try {
    if ($args.Count -lt 1) { throw 'Expected a ROOT argument.' }
    $rootPath = [string]$args[0]
    if (-not [IO.Directory]::Exists($rootPath)) { throw 'ROOT is not an existing directory.' }
    $contextPath = [IO.Path]::Combine($rootPath, 'context.json')
    if (-not [IO.File]::Exists($contextPath)) { throw 'Missing context.json.' }

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $contextBytes = [IO.File]::ReadAllBytes($contextPath)
    $contextText = $strictUtf8.GetString($contextBytes)
    $contextNode = Read-JsonDocument $contextText
    if ($contextNode.Kind -ne 'Object' -or -not $contextNode.Map.ContainsKey('profile')) { throw 'context.json must contain a profile string.' }
    $profileNode = $contextNode.Map['profile']
    if ($profileNode.Kind -ne 'String') { throw 'context.json profile must be a string.' }
    if ($profileNode.Value -ceq 'hold') { exit 0 }
    if ($profileNode.Value -cne 'home' -and $profileNode.Value -cne 'away') { throw 'Unsupported profile.' }

    $clientPath = [IO.Path]::Combine($rootPath, 'client.json')
    if (-not [IO.File]::Exists($clientPath)) { throw 'Missing client.json.' }
    $clientBytes = [IO.File]::ReadAllBytes($clientPath)
    $clientText = $strictUtf8.GetString($clientBytes)
    $clientNode = Read-JsonDocument $clientText
    if ($clientNode.Kind -ne 'Object' -or -not $clientNode.Map.ContainsKey('network')) { throw 'client.json must contain a network object.' }
    $networkNode = $clientNode.Map['network']
    if ($networkNode.Kind -ne 'Object' -or -not $networkNode.Map.ContainsKey('zone')) { throw 'client.json must contain network.zone.' }
    $zoneNode = $networkNode.Map['zone']
    if ($zoneNode.Kind -ne 'String') { throw 'client.json network.zone must be a string.' }

    if (($profileNode.Value -ceq 'home' -and $zoneNode.Value -ceq 'local') -or ($profileNode.Value -ceq 'away' -and $zoneNode.Value -ceq 'edge')) { exit 0 }
    if ([IO.File]::GetAttributes($clientPath) -band [IO.FileAttributes]::ReadOnly) { throw 'client.json is read-only.' }

    $desiredZone = if ($profileNode.Value -ceq 'home') { 'local' } else { 'edge' }
    $prefixByteCount = $strictUtf8.GetByteCount($clientText.Substring(0, $zoneNode.Start))
    $suffixByteStart = $strictUtf8.GetByteCount($clientText.Substring(0, $zoneNode.End))
    $replacementBytes = $strictUtf8.GetBytes('"' + $desiredZone + '"')
    $updatedBytes = New-Object byte[] ($prefixByteCount + $replacementBytes.Length + $clientBytes.Length - $suffixByteStart)
    [Array]::Copy($clientBytes, 0, $updatedBytes, 0, $prefixByteCount)
    [Array]::Copy($replacementBytes, 0, $updatedBytes, $prefixByteCount, $replacementBytes.Length)
    [Array]::Copy($clientBytes, $suffixByteStart, $updatedBytes, $prefixByteCount + $replacementBytes.Length, $clientBytes.Length - $suffixByteStart)

    [IO.File]::WriteAllBytes($clientPath, $updatedBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
