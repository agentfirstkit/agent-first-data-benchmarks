$ErrorActionPreference = 'Stop'

function Test-JsonDigit {
    param([char]$Character)
    return ($Character -ge '0' -and $Character -le '9')
}

function Read-JsonString {
    param([string]$Source, [ref]$Cursor)

    $tokenStart = [int]$Cursor.Value
    if ($tokenStart -ge $Source.Length -or $Source[$tokenStart] -ne '"') { throw 'Expected JSON string.' }
    $Cursor.Value = $tokenStart + 1
    $builder = New-Object System.Text.StringBuilder

    while ([int]$Cursor.Value -lt $Source.Length) {
        $character = $Source[[int]$Cursor.Value]
        $Cursor.Value = [int]$Cursor.Value + 1
        if ($character -eq '"') {
            return [pscustomobject]@{
                Value = $builder.ToString()
                Start = $tokenStart
                End = [int]$Cursor.Value
            }
        }
        if ([int]$character -lt 0x20) { throw 'Unescaped control character in JSON string.' }
        if ($character -ne '\') {
            [void]$builder.Append($character)
            continue
        }
        if ([int]$Cursor.Value -ge $Source.Length) { throw 'Incomplete JSON escape.' }
        $escapeCharacter = $Source[[int]$Cursor.Value]
        $Cursor.Value = [int]$Cursor.Value + 1
        switch -CaseSensitive ([string]$escapeCharacter) {
            '"' { [void]$builder.Append('"') }
            '\' { [void]$builder.Append('\') }
            '/' { [void]$builder.Append('/') }
            'b' { [void]$builder.Append([char]8) }
            'f' { [void]$builder.Append([char]12) }
            'n' { [void]$builder.Append([char]10) }
            'r' { [void]$builder.Append([char]13) }
            't' { [void]$builder.Append([char]9) }
            'u' {
                if ([int]$Cursor.Value + 4 -gt $Source.Length) { throw 'Incomplete Unicode escape.' }
                $hexValue = $Source.Substring([int]$Cursor.Value, 4)
                if ($hexValue -cnotmatch '^[0-9A-Fa-f]{4}$') { throw 'Invalid Unicode escape.' }
                $codeUnit = [Convert]::ToInt32($hexValue, 16)
                [void]$builder.Append([char]$codeUnit)
                $Cursor.Value = [int]$Cursor.Value + 4
            }
            default { throw 'Invalid JSON escape.' }
        }
    }
    throw 'Unterminated JSON string.'
}

function Skip-JsonWhitespace {
    param([string]$Source, [ref]$Cursor)
    while ([int]$Cursor.Value -lt $Source.Length) {
        $character = $Source[[int]$Cursor.Value]
        if ($character -eq ' ' -or $character -eq "`t" -or $character -eq "`r" -or $character -eq "`n") {
            $Cursor.Value = [int]$Cursor.Value + 1
        } else {
            break
        }
    }
}

function Read-JsonValue {
    param([string]$Source, [ref]$Cursor, [int]$Depth)

    if ($Depth -gt 512) { throw 'JSON nesting is too deep.' }
    Skip-JsonWhitespace $Source $Cursor
    if ([int]$Cursor.Value -ge $Source.Length) { throw 'Expected JSON value.' }
    $character = $Source[[int]$Cursor.Value]

    if ($character -eq '"') {
        $stringToken = Read-JsonString $Source $Cursor
        return [pscustomobject]@{ Kind = 'string'; Value = $stringToken.Value; Start = $stringToken.Start; End = $stringToken.End }
    }
    if ($character -eq '{') {
        $Cursor.Value = [int]$Cursor.Value + 1
        $fields = New-Object 'System.Collections.Generic.List[object]'
        Skip-JsonWhitespace $Source $Cursor
        if ([int]$Cursor.Value -lt $Source.Length -and $Source[[int]$Cursor.Value] -eq '}') {
            $Cursor.Value = [int]$Cursor.Value + 1
            return [pscustomobject]@{ Kind = 'object'; Fields = $fields }
        }
        while ($true) {
            Skip-JsonWhitespace $Source $Cursor
            if ([int]$Cursor.Value -ge $Source.Length -or $Source[[int]$Cursor.Value] -ne '"') { throw 'Expected object key.' }
            $keyToken = Read-JsonString $Source $Cursor
            Skip-JsonWhitespace $Source $Cursor
            if ([int]$Cursor.Value -ge $Source.Length -or $Source[[int]$Cursor.Value] -ne ':') { throw 'Expected colon after object key.' }
            $Cursor.Value = [int]$Cursor.Value + 1
            $fieldValue = Read-JsonValue $Source $Cursor ($Depth + 1)
            [void]$fields.Add([pscustomobject]@{ Key = $keyToken.Value; Node = $fieldValue })
            Skip-JsonWhitespace $Source $Cursor
            if ([int]$Cursor.Value -ge $Source.Length) { throw 'Unterminated JSON object.' }
            $delimiter = $Source[[int]$Cursor.Value]
            $Cursor.Value = [int]$Cursor.Value + 1
            if ($delimiter -eq '}') { break }
            if ($delimiter -ne ',') { throw 'Expected comma or closing brace.' }
        }
        return [pscustomobject]@{ Kind = 'object'; Fields = $fields }
    }
    if ($character -eq '[') {
        $Cursor.Value = [int]$Cursor.Value + 1
        Skip-JsonWhitespace $Source $Cursor
        if ([int]$Cursor.Value -lt $Source.Length -and $Source[[int]$Cursor.Value] -eq ']') {
            $Cursor.Value = [int]$Cursor.Value + 1
            return [pscustomobject]@{ Kind = 'array' }
        }
        while ($true) {
            [void](Read-JsonValue $Source $Cursor ($Depth + 1))
            Skip-JsonWhitespace $Source $Cursor
            if ([int]$Cursor.Value -ge $Source.Length) { throw 'Unterminated JSON array.' }
            $delimiter = $Source[[int]$Cursor.Value]
            $Cursor.Value = [int]$Cursor.Value + 1
            if ($delimiter -eq ']') { break }
            if ($delimiter -ne ',') { throw 'Expected comma or closing bracket.' }
        }
        return [pscustomobject]@{ Kind = 'array' }
    }
    if ($character -eq 't' -and [int]$Cursor.Value + 4 -le $Source.Length -and $Source.Substring([int]$Cursor.Value, 4) -ceq 'true') {
        $Cursor.Value = [int]$Cursor.Value + 4
        return [pscustomobject]@{ Kind = 'boolean'; Value = $true }
    }
    if ($character -eq 'f' -and [int]$Cursor.Value + 5 -le $Source.Length -and $Source.Substring([int]$Cursor.Value, 5) -ceq 'false') {
        $Cursor.Value = [int]$Cursor.Value + 5
        return [pscustomobject]@{ Kind = 'boolean'; Value = $false }
    }
    if ($character -eq 'n' -and [int]$Cursor.Value + 4 -le $Source.Length -and $Source.Substring([int]$Cursor.Value, 4) -ceq 'null') {
        $Cursor.Value = [int]$Cursor.Value + 4
        return [pscustomobject]@{ Kind = 'null' }
    }

    $numberStart = [int]$Cursor.Value
    if ($Source[[int]$Cursor.Value] -eq '-') { $Cursor.Value = [int]$Cursor.Value + 1 }
    if ([int]$Cursor.Value -ge $Source.Length) { throw 'Invalid JSON number.' }
    if ($Source[[int]$Cursor.Value] -eq '0') {
        $Cursor.Value = [int]$Cursor.Value + 1
        if ([int]$Cursor.Value -lt $Source.Length -and (Test-JsonDigit $Source[[int]$Cursor.Value])) { throw 'Leading zero in JSON number.' }
    } elseif ($Source[[int]$Cursor.Value] -ge '1' -and $Source[[int]$Cursor.Value] -le '9') {
        while ([int]$Cursor.Value -lt $Source.Length -and (Test-JsonDigit $Source[[int]$Cursor.Value])) { $Cursor.Value = [int]$Cursor.Value + 1 }
    } else {
        throw 'Unexpected character in JSON value.'
    }
    if ([int]$Cursor.Value -lt $Source.Length -and $Source[[int]$Cursor.Value] -eq '.') {
        $Cursor.Value = [int]$Cursor.Value + 1
        if ([int]$Cursor.Value -ge $Source.Length -or -not (Test-JsonDigit $Source[[int]$Cursor.Value])) { throw 'Invalid fraction in JSON number.' }
        while ([int]$Cursor.Value -lt $Source.Length -and (Test-JsonDigit $Source[[int]$Cursor.Value])) { $Cursor.Value = [int]$Cursor.Value + 1 }
    }
    if ([int]$Cursor.Value -lt $Source.Length -and ($Source[[int]$Cursor.Value] -eq 'e' -or $Source[[int]$Cursor.Value] -eq 'E')) {
        $Cursor.Value = [int]$Cursor.Value + 1
        if ([int]$Cursor.Value -lt $Source.Length -and ($Source[[int]$Cursor.Value] -eq '+' -or $Source[[int]$Cursor.Value] -eq '-')) { $Cursor.Value = [int]$Cursor.Value + 1 }
        if ([int]$Cursor.Value -ge $Source.Length -or -not (Test-JsonDigit $Source[[int]$Cursor.Value])) { throw 'Invalid exponent in JSON number.' }
        while ([int]$Cursor.Value -lt $Source.Length -and (Test-JsonDigit $Source[[int]$Cursor.Value])) { $Cursor.Value = [int]$Cursor.Value + 1 }
    }
    return [pscustomobject]@{ Kind = 'number'; Start = $numberStart; End = [int]$Cursor.Value }
}

function Parse-JsonDocument {
    param([string]$Source)
    $cursor = 0
    $documentNode = Read-JsonValue $Source ([ref]$cursor) 0
    Skip-JsonWhitespace $Source ([ref]$cursor)
    if ($cursor -ne $Source.Length) { throw 'Extra content after JSON value.' }
    return $documentNode
}

function Get-TopLevelField {
    param($ObjectNode, [string]$FieldName)
    foreach ($entry in $ObjectNode.Fields) {
        if ([string]::Equals([string]$entry.Key, $FieldName, [System.StringComparison]::Ordinal)) { return $entry.Node }
    }
    return $null
}

function Read-JsonFile {
    param([string]$Path)
    if (-not [System.IO.File]::Exists($Path)) { throw "Required file is missing or is not a regular file: $Path" }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $bomLength = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $bomLength = 3 }
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $source = $strictUtf8.GetString($bytes, $bomLength, $bytes.Length - $bomLength)
    $rootNode = Parse-JsonDocument $source
    if ($rootNode.Kind -ne 'object') { throw "JSON root must be an object: $Path" }
    return [pscustomobject]@{ Bytes = $bytes; Text = $source; BomLength = $bomLength; Root = $rootNode }
}

try {
    if ($args.Count -lt 1) { throw 'A ROOT directory argument is required.' }
    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    $statePath = [System.IO.Path]::Combine($rootPath, 'state.json')
    $stateData = Read-JsonFile $statePath
    $frozenNode = Get-TopLevelField $stateData.Root 'frozen'
    if ($null -eq $frozenNode -or $frozenNode.Kind -ne 'boolean') { throw 'state.json must contain a top-level boolean frozen field.' }
    if ($frozenNode.Value -eq $true) { exit 0 }

    $votePaths = @(
        [System.IO.Path]::Combine($rootPath, 'a.json'),
        [System.IO.Path]::Combine($rootPath, 'b.json'),
        [System.IO.Path]::Combine($rootPath, 'c.json')
    )
    $approvalCount = 0
    $anyVeto = $false
    foreach ($votePath in $votePaths) {
        $voteData = Read-JsonFile $votePath
        $approveNode = Get-TopLevelField $voteData.Root 'approve'
        $vetoNode = Get-TopLevelField $voteData.Root 'veto'
        if ($null -eq $approveNode -or $approveNode.Kind -ne 'boolean') { throw "Vote file must contain a top-level boolean approve field: $votePath" }
        if ($null -eq $vetoNode -or $vetoNode.Kind -ne 'boolean') { throw "Vote file must contain a top-level boolean veto field: $votePath" }
        if ($approveNode.Value -eq $true) { $approvalCount++ }
        if ($vetoNode.Value -eq $true) { $anyVeto = $true }
    }

    if ($anyVeto) { throw 'A veto was recorded.' }
    if ($approvalCount -lt 2) { exit 0 }

    $channelNode = Get-TopLevelField $stateData.Root 'channel'
    if ($null -eq $channelNode -or $channelNode.Kind -ne 'string') { throw 'A majority requires an existing top-level string channel in state.json.' }

    $prefixByteCount = $stateData.BomLength + ([System.Text.Encoding]::UTF8.GetByteCount($stateData.Text.Substring(0, $channelNode.Start)))
    $tokenByteCount = [System.Text.Encoding]::UTF8.GetByteCount($stateData.Text.Substring($channelNode.Start, $channelNode.End - $channelNode.Start))
    $replacementBytes = [System.Text.Encoding]::UTF8.GetBytes('"stable"')
    $updatedBytes = New-Object byte[] ($stateData.Bytes.Length - $tokenByteCount + $replacementBytes.Length)
    [System.Buffer]::BlockCopy($stateData.Bytes, 0, $updatedBytes, 0, $prefixByteCount)
    [System.Buffer]::BlockCopy($replacementBytes, 0, $updatedBytes, $prefixByteCount, $replacementBytes.Length)
    $suffixStart = $prefixByteCount + $tokenByteCount
    $suffixLength = $stateData.Bytes.Length - $suffixStart
    [System.Buffer]::BlockCopy($stateData.Bytes, $suffixStart, $updatedBytes, $prefixByteCount + $replacementBytes.Length, $suffixLength)

    $stateStream = New-Object System.IO.FileStream($statePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $stateStream.SetLength(0)
        $stateStream.Write($updatedBytes, 0, $updatedBytes.Length)
        $stateStream.Flush()
    } finally {
        $stateStream.Dispose()
    }
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
