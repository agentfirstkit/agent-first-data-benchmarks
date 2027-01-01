function Skip-JsonWhitespace {
    param([string]$Text, [int]$Position)
    while ($Position -lt $Text.Length) {
        $Code = [int][char]$Text[$Position]
        if ($Code -ne 32 -and $Code -ne 9 -and $Code -ne 10 -and $Code -ne 13) { break }
        $Position++
    }
    return $Position
}

function Read-JsonStringToken {
    param([string]$Text, [int]$Start)
    if ($Start -ge $Text.Length -or $Text[$Start] -ne '"') { throw 'Expected a JSON string.' }
    $Builder = New-Object System.Text.StringBuilder
    $Position = $Start + 1
    while ($Position -lt $Text.Length) {
        $Character = $Text[$Position]
        if ($Character -eq '"') {
            return [pscustomobject]@{ End = $Position + 1; Value = $Builder.ToString() }
        }
        if ($Character -eq '\') {
            $Position++
            if ($Position -ge $Text.Length) { throw 'Malformed JSON string.' }
            $Escape = $Text[$Position]
            switch ([string]$Escape) {
                '"' { [void]$Builder.Append('"') }
                '\' { [void]$Builder.Append('\') }
                '/'  { [void]$Builder.Append('/') }
                'b'  { [void]$Builder.Append([char]8) }
                'f'  { [void]$Builder.Append([char]12) }
                'n'  { [void]$Builder.Append([char]10) }
                'r'  { [void]$Builder.Append([char]13) }
                't'  { [void]$Builder.Append([char]9) }
                'u' {
                    if ($Position + 4 -ge $Text.Length) { throw 'Malformed JSON Unicode escape.' }
                    $Hex = $Text.Substring($Position + 1, 4)
                    $Number = 0
                    if (-not [int]::TryParse($Hex, [Globalization.NumberStyles]::HexNumber, [Globalization.CultureInfo]::InvariantCulture, [ref]$Number)) { throw 'Malformed JSON Unicode escape.' }
                    [void]$Builder.Append([char]$Number)
                    $Position += 4
                }
                default { throw 'Malformed JSON escape.' }
            }
        }
        else {
            [void]$Builder.Append($Character)
        }
        $Position++
    }
    throw 'Unterminated JSON string.'
}

function Get-JsonValueEnd {
    param([string]$Text, [int]$Start)
    if ($Start -lt $Text.Length -and $Text[$Start] -eq '"') {
        return (Read-JsonStringToken $Text $Start).End
    }
    $Depth = 0
    $Position = $Start
    while ($Position -lt $Text.Length) {
        $Character = $Text[$Position]
        if ($Character -eq '"') {
            $Token = Read-JsonStringToken $Text $Position
            $Position = $Token.End
            continue
        }
        if ($Character -eq '{' -or $Character -eq '[') {
            $Depth++
            $Position++
            continue
        }
        if ($Character -eq '}' -or $Character -eq ']') {
            if ($Depth -eq 0) { return $Position }
            $Depth--
            $Position++
            if ($Depth -eq 0) { return $Position }
            continue
        }
        if ($Character -eq ',' -and $Depth -eq 0) { return $Position }
        if ($Depth -eq 0 -and ($Character -eq ' ' -or $Character -eq "`t" -or $Character -eq "`r" -or $Character -eq "`n")) { return $Position }
        $Position++
    }
    return $Text.Length
}

function Find-TopLevelStateToken {
    param([string]$Text)
    $Position = 0
    if ($Text.Length -gt 0 -and [int][char]$Text[0] -eq 0xFEFF) { $Position++ }
    $Position = Skip-JsonWhitespace $Text $Position
    if ($Position -ge $Text.Length -or $Text[$Position] -ne '{') { throw 'queue.json must be a JSON object.' }
    $Position++
    while ($true) {
        $Position = Skip-JsonWhitespace $Text $Position
        if ($Position -ge $Text.Length -or $Text[$Position] -eq '}') { throw 'Missing top-level state key.' }
        $KeyToken = Read-JsonStringToken $Text $Position
        $Position = Skip-JsonWhitespace $Text $KeyToken.End
        if ($Position -ge $Text.Length -or $Text[$Position] -ne ':') { throw 'Malformed JSON object.' }
        $Position = Skip-JsonWhitespace $Text ($Position + 1)
        if ($KeyToken.Value -ceq 'state') {
            if ($Position -ge $Text.Length -or $Text[$Position] -ne '"') { throw 'state must be a string.' }
            $ValueToken = Read-JsonStringToken $Text $Position
            return [pscustomobject]@{ Start = $Position; End = $ValueToken.End }
        }
        $Position = Get-JsonValueEnd $Text $Position
        $Position = Skip-JsonWhitespace $Text $Position
        if ($Position -lt $Text.Length -and $Text[$Position] -eq ',') {
            $Position++
            continue
        }
        if ($Position -lt $Text.Length -and $Text[$Position] -eq '}') { throw 'Missing top-level state key.' }
        throw 'Malformed JSON object.'
    }
}

function Read-AfdataRaw {
    param([string]$FilePath, [string]$Pointer, [string]$RequiredType)
    $RawResult = & afdata read $FilePath $Pointer --raw --to text --require-type $RequiredType
    $AfExit = $LASTEXITCODE
    if ($AfExit -ne 0) { throw "afdata rejected $FilePath at $Pointer (exit $AfExit)." }
    return [string]$RawResult
}

function Convert-CheckedLoad {
    param([string]$RawNumber, [string]$FieldName)
    $ParsedNumber = 0
    if (-not [int]::TryParse($RawNumber, [Globalization.NumberStyles]::None, [Globalization.CultureInfo]::InvariantCulture, [ref]$ParsedNumber)) { throw "$FieldName is not an integer from 0 through 9999." }
    if ($ParsedNumber -lt 0 -or $ParsedNumber -gt 9999) { throw "$FieldName is not an integer from 0 through 9999." }
    return $ParsedNumber
}

try {
    if ($args.Count -lt 1) { throw 'ROOT is required.' }
    $RootPath = [IO.Path]::GetFullPath([string]$args[0])
    $QueuePath = [IO.Path]::GetFullPath([IO.Path]::Combine($RootPath, 'queue.json'))
    $LoadsPath = [IO.Path]::GetFullPath([IO.Path]::Combine($RootPath, 'loads.json'))

    $OldState = Read-AfdataRaw $QueuePath '/state' 'string'
    if ($OldState -ceq 'closed') { exit 0 }
    if ($OldState -cne 'open' -and $OldState -cne 'full') { throw 'queue.json state must be closed, open, or full.' }

    $LeftRaw = Read-AfdataRaw $LoadsPath '/left' 'integer'
    $LeftLoad = Convert-CheckedLoad $LeftRaw 'left'
    $RightRaw = Read-AfdataRaw $LoadsPath '/right' 'integer'
    $RightLoad = Convert-CheckedLoad $RightRaw 'right'
    $LimitRaw = Read-AfdataRaw $LoadsPath '/limit' 'integer'
    $LoadLimit = Convert-CheckedLoad $LimitRaw 'limit'

    $NextState = 'open'
    if (($LeftLoad + $RightLoad) -ge $LoadLimit) { $NextState = 'full' }

    $OriginalBytes = [IO.File]::ReadAllBytes($QueuePath)
    $StrictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $QueueText = $StrictUtf8.GetString($OriginalBytes)
    $StateToken = Find-TopLevelStateToken $QueueText
    $Utf8PrefixLength = $StrictUtf8.GetByteCount($QueueText.Substring(0, $StateToken.Start))
    $Utf8TokenLength = $StrictUtf8.GetByteCount($QueueText.Substring($StateToken.Start, $StateToken.End - $StateToken.Start))
    $ReplacementBytes = [Text.Encoding]::ASCII.GetBytes(('"' + $NextState + '"'))
    $ResultLength = $OriginalBytes.Length - $Utf8TokenLength + $ReplacementBytes.Length
    $UpdatedBytes = New-Object byte[] $ResultLength
    if ($Utf8PrefixLength -gt 0) { [Array]::Copy($OriginalBytes, 0, $UpdatedBytes, 0, $Utf8PrefixLength) }
    [Array]::Copy($ReplacementBytes, 0, $UpdatedBytes, $Utf8PrefixLength, $ReplacementBytes.Length)
    $SuffixSource = $Utf8PrefixLength + $Utf8TokenLength
    $SuffixLength = $OriginalBytes.Length - $SuffixSource
    if ($SuffixLength -gt 0) { [Array]::Copy($OriginalBytes, $SuffixSource, $UpdatedBytes, $Utf8PrefixLength + $ReplacementBytes.Length, $SuffixLength) }

    $TemporaryPath = $null
    $BackupPath = $null
    try {
        $UniqueSuffix = [Guid]::NewGuid().ToString('N')
        $TemporaryPath = $QueuePath + '.' + $UniqueSuffix + '.tmp'
        $BackupPath = $QueuePath + '.' + $UniqueSuffix + '.bak'
        $OutputStream = New-Object IO.FileStream($TemporaryPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $OutputStream.Write($UpdatedBytes, 0, $UpdatedBytes.Length) }
        finally { $OutputStream.Dispose() }

        $CurrentState = Read-AfdataRaw $QueuePath '/state' 'string'
        if ($CurrentState -cne $OldState) { throw 'queue.json state changed before update.' }
        $CurrentBytes = [IO.File]::ReadAllBytes($QueuePath)
        if ($CurrentBytes.Length -ne $OriginalBytes.Length) { throw 'queue.json changed before update.' }
        for ($ByteIndex = 0; $ByteIndex -lt $OriginalBytes.Length; $ByteIndex++) {
            if ($CurrentBytes[$ByteIndex] -ne $OriginalBytes[$ByteIndex]) { throw 'queue.json changed before update.' }
        }
        [IO.File]::Replace($TemporaryPath, $QueuePath, $BackupPath)
        $TemporaryPath = $null
        if ([IO.File]::Exists($BackupPath)) { [IO.File]::Delete($BackupPath) }
        $BackupPath = $null
    }
    finally {
        if ($null -ne $TemporaryPath -and [IO.File]::Exists($TemporaryPath)) { [IO.File]::Delete($TemporaryPath) }
        if ($null -ne $BackupPath -and [IO.File]::Exists($BackupPath)) { [IO.File]::Delete($BackupPath) }
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
