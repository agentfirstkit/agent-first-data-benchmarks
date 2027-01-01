$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Fail([string]$Message) { throw $Message }
function PeekChar {
    if ($script:Pos -ge $script:Text.Length) { return [char]0 }
    return $script:Text[$script:Pos]
}
function Is-HSpace([char]$C) { return ($C -eq ' ' -or $C -eq "`t") }
function Skip-HSpace { while ($script:Pos -lt $script:Text.Length -and (Is-HSpace $script:Text[$script:Pos])) { $script:Pos++ } }
function Skip-Comment {
    if ((PeekChar) -eq '#') {
        while ($script:Pos -lt $script:Text.Length -and $script:Text[$script:Pos] -ne "`n" -and $script:Text[$script:Pos] -ne "`r") {
            $commentChar = $script:Text[$script:Pos]
            if (([int]$commentChar -lt 0x20 -and $commentChar -ne "`t") -or [int]$commentChar -eq 0x7f) { Fail 'Control character in comment' }
            $script:Pos++
        }
    }
}
function Skip-Newline {
    if ((PeekChar) -eq "`r") {
        if ($script:Pos + 1 -ge $script:Text.Length -or $script:Text[$script:Pos + 1] -ne "`n") { Fail 'Invalid bare carriage return' }
        $script:Pos += 2; return $true
    }
    if ((PeekChar) -eq "`n") { $script:Pos++; return $true }
    return $false
}
function Make-PathKey([object[]]$Parts) {
    $builder = New-Object System.Text.StringBuilder
    foreach ($part in $Parts) { [void]$builder.Append(([string]$part).Length); [void]$builder.Append(':'); [void]$builder.Append([string]$part); [void]$builder.Append(';') }
    return $builder.ToString()
}
function Read-QuotedString([bool]$AllowMultiline) {
    $quote = PeekChar
    $triple = ([string]$quote * 3)
    $multi = ($script:Pos + 2 -lt $script:Text.Length -and $script:Text.Substring($script:Pos,3) -ceq $triple)
    if ($multi -and -not $AllowMultiline) { Fail 'Invalid quoted key' }
    if ($multi) { $script:Pos += 3 } else { $script:Pos++ }
    $builder = New-Object System.Text.StringBuilder
    if ($multi -and ((PeekChar) -eq "`r" -or (PeekChar) -eq "`n")) { [void](Skip-Newline) }
    while ($script:Pos -lt $script:Text.Length) {
        $char = $script:Text[$script:Pos]
        if ($multi -and $char -eq $quote) {
            $quoteRun = 0
            while ($script:Pos + $quoteRun -lt $script:Text.Length -and $script:Text[$script:Pos + $quoteRun] -eq $quote) { $quoteRun++ }
            if ($quoteRun -ge 3) {
                if ($quoteRun -gt 5) { Fail 'Too many quotes at end of multiline string' }
                for ($quoteIndex=3; $quoteIndex -lt $quoteRun; $quoteIndex++) { [void]$builder.Append($quote) }
                $script:Pos += $quoteRun; return $builder.ToString()
            }
        }
        if (-not $multi -and $char -eq $quote) { $script:Pos++; return $builder.ToString() }
        if ($char -eq $quote -and $multi) { [void]$builder.Append($char); $script:Pos++; continue }
        if ($quote -eq '"' -and $char -eq '\') {
            $script:Pos++
            if ($script:Pos -ge $script:Text.Length) { Fail 'Invalid string escape' }
            $escapeChar = $script:Text[$script:Pos]; $script:Pos++
            switch -CaseSensitive ([string]$escapeChar) {
                'b' { [void]$builder.Append([char]8) } 't' { [void]$builder.Append([char]9) } 'n' { [void]$builder.Append([char]10) }
                'f' { [void]$builder.Append([char]12) } 'r' { [void]$builder.Append([char]13) } '"' { [void]$builder.Append('"') } '\' { [void]$builder.Append('\') }
                'u' { if ($script:Pos + 4 -gt $script:Text.Length) { Fail 'Invalid Unicode escape' }; $hex = $script:Text.Substring($script:Pos,4); if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { Fail 'Invalid Unicode escape' }; $unicodeValue = [Convert]::ToInt32($hex,16); if ($unicodeValue -ge 0xd800 -and $unicodeValue -le 0xdfff) { Fail 'Invalid Unicode code point' }; [void]$builder.Append([char]$unicodeValue); $script:Pos += 4 }
                'U' { if ($script:Pos + 8 -gt $script:Text.Length) { Fail 'Invalid Unicode escape' }; $hex = $script:Text.Substring($script:Pos,8); if ($hex -notmatch '^[0-9A-Fa-f]{8}$') { Fail 'Invalid Unicode escape' }; $codePoint = [Convert]::ToInt64($hex,16); if ($codePoint -gt 0x10ffff -or ($codePoint -ge 0xd800 -and $codePoint -le 0xdfff)) { Fail 'Invalid Unicode code point' }; [void]$builder.Append([char]::ConvertFromUtf32([int]$codePoint)); $script:Pos += 8 }
                default { if ($multi -and ($escapeChar -eq "`r" -or $escapeChar -eq "`n" -or $escapeChar -eq ' ' -or $escapeChar -eq "`t")) { while ($script:Pos -lt $script:Text.Length -and ($script:Text[$script:Pos] -eq ' ' -or $script:Text[$script:Pos] -eq "`t" -or $script:Text[$script:Pos] -eq "`r" -or $script:Text[$script:Pos] -eq "`n")) { $script:Pos++ } } else { Fail 'Invalid string escape' } }
            }
            continue
        }
        if (-not $multi -and ($char -eq "`r" -or $char -eq "`n")) { Fail 'Newline in string' }
        if ($multi -and $char -eq "`r" -and ($script:Pos + 1 -ge $script:Text.Length -or $script:Text[$script:Pos + 1] -ne "`n")) { Fail 'Invalid carriage return in multiline string' }
        if (([int]$char -lt 0x20 -and $char -ne "`t" -and -not ($multi -and ($char -eq "`r" -or $char -eq "`n"))) -or [int]$char -eq 0x7f) { Fail 'Control character in string' }
        [void]$builder.Append($char); $script:Pos++
    }
    Fail 'Unterminated string'
}
function Read-Key {
    Skip-HSpace
    $char = PeekChar
    if ($char -eq '"' -or $char -eq "'") { return (Read-QuotedString $false) }
    $start = $script:Pos
    while ($script:Pos -lt $script:Text.Length -and $script:Text[$script:Pos] -match '[A-Za-z0-9_-]') { $script:Pos++ }
    if ($script:Pos -eq $start) { Fail 'Invalid key' }
    return $script:Text.Substring($start,$script:Pos-$start)
}
function Read-KeyPath {
    $parts = New-Object System.Collections.Generic.List[string]
    [void]$parts.Add((Read-Key))
    while ($true) { Skip-HSpace; if ((PeekChar) -ne '.') { break }; $script:Pos++; [void]$parts.Add((Read-Key)) }
    return ,$parts.ToArray()
}
function Record-Value([object[]]$FullPath, [string]$Kind, [string]$Value, [int]$Start, [int]$End, [int]$InlineStart = -1) {
    $key = Make-PathKey $FullPath
    for ($prefixLength=1; $prefixLength -lt $FullPath.Length; $prefixLength++) {
        $ancestorKey = Make-PathKey ([object[]]$FullPath[0..($prefixLength-1)])
        if ($script:Assignments.ContainsKey($ancestorKey)) { Fail 'TOML value conflicts with a parent value' }
    }
    if ($script:Assignments.ContainsKey($key)) { Fail 'Duplicate TOML key' }
    foreach ($knownKey in $script:Assignments.Keys) {
        $knownPath = [object[]]$script:AssignmentPaths[$knownKey]
        if ($knownPath.Length -le $FullPath.Length) { continue }
        $isChild = $true
        for ($knownIndex=0; $knownIndex -lt $FullPath.Length; $knownIndex++) { if ([string]$knownPath[$knownIndex] -cne [string]$FullPath[$knownIndex]) { $isChild=$false; break } }
        if ($isChild -and ($Kind -cne 'table' -or $script:Assignments[$knownKey]['Order'] -le $InlineStart)) { Fail 'TOML value conflicts with a child value' }
    }
    $script:AssignmentCounter++
    $script:Assignments[$key] = @{ Kind=$Kind; Value=$Value; Start=$Start; End=$End; Order=$script:AssignmentCounter }
    $script:AssignmentPaths[$key] = @($FullPath)
    if ($key -ceq $script:TargetKey) { $script:TargetCount++; $script:TargetValue = $script:Assignments[$key] }
}
function Validate-TomlDate([string]$Raw) {
    $dateMatch = [regex]::Match($Raw,'^(\d{4})-(\d{2})-(\d{2})')
    if ($dateMatch.Success) {
        $year = [int]$dateMatch.Groups[1].Value; $month = [int]$dateMatch.Groups[2].Value; $day = [int]$dateMatch.Groups[3].Value
        if ($year -lt 1 -or $month -lt 1 -or $month -gt 12 -or $day -lt 1 -or $day -gt [DateTime]::DaysInMonth($year,$month)) { Fail 'Invalid TOML date' }
        if ($Raw.Length -gt 10) {
            $timePart = $Raw.Substring(10)
            $timeMatch = [regex]::Match($timePart,'^[Tt ](\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?([Zz]|[+-](\d{2}):(\d{2}))?$')
            if (-not $timeMatch.Success) { Fail 'Invalid TOML date-time' }
            Validate-TomlTime $timeMatch
        }
    } elseif ($Raw -match '^\d{2}:') {
        $timeMatch = [regex]::Match($Raw,'^(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?$')
        if (-not $timeMatch.Success) { Fail 'Invalid TOML time' }
        Validate-TomlTime $timeMatch
    }
}
function Validate-TomlTime($TimeMatch) {
    $hour = [int]$TimeMatch.Groups[1].Value; $minute = [int]$TimeMatch.Groups[2].Value; $second = [int]$TimeMatch.Groups[3].Value
    if ($hour -gt 23 -or $minute -gt 59 -or $second -gt 60) { Fail 'Invalid TOML time' }
    if ($TimeMatch.Groups.Count -gt 5 -and $TimeMatch.Groups[5].Success) {
        $offsetHour = [int]$TimeMatch.Groups[6].Value; $offsetMinute = [int]$TimeMatch.Groups[7].Value
        if ($offsetHour -gt 23 -or $offsetMinute -gt 59) { Fail 'Invalid TOML offset' }
    }
}
function Parse-Value([object[]]$FullPath, [bool]$Record = $true) {
    Skip-HSpace
    $start = $script:Pos
    $char = PeekChar
    if ($char -eq '"' -or $char -eq "'") {
        $decoded = Read-QuotedString $true; $end = $script:Pos
        if ($Record) { Record-Value $FullPath 'string' $decoded $start $end }
        return
    }
    if ($char -eq '[') {
        $script:Pos++
        while ($true) {
            while ($true) { Skip-HSpace; if ((PeekChar) -eq '#') { Skip-Comment }; if (Skip-Newline) { continue }; break }
            if ((PeekChar) -eq ']') { $script:Pos++; break }
            if ($script:Pos -ge $script:Text.Length) { Fail 'Unterminated array' }
            Parse-Value (@()) $false
            Skip-HSpace
            if ((PeekChar) -eq ',') { $script:Pos++; continue }
            if ((PeekChar) -eq ']') { continue }
            Fail 'Expected comma or closing bracket'
        }
        if ($Record) { Record-Value $FullPath 'array' '' $start $script:Pos }
        return
    }
    if ($char -eq '{') {
        $script:Pos++; $inlineSeen = [System.Collections.Hashtable]::new([System.StringComparer]::Ordinal); $inlineOrderStart = $script:AssignmentCounter; Skip-HSpace
        if ((PeekChar) -eq '}') { $script:Pos++; if ($Record) { Record-Value $FullPath 'table' '' $start $script:Pos $inlineOrderStart }; return }
        while ($true) {
            $relative = Read-KeyPath
            $combined = New-Object System.Collections.Generic.List[string]
            foreach ($part in $FullPath) { [void]$combined.Add([string]$part) }
            foreach ($part in $relative) { [void]$combined.Add([string]$part) }
            $inlineKey = Make-PathKey $combined.ToArray()
            if ($inlineSeen.ContainsKey($inlineKey)) { Fail 'Duplicate inline-table key' }; $inlineSeen[$inlineKey]=$true
            Skip-HSpace
            if ((PeekChar) -ne '=') { Fail 'Expected equals sign' }; $script:Pos++
            Parse-Value $combined.ToArray() $Record
            Skip-HSpace
            if ((PeekChar) -eq ',') { $script:Pos++; Skip-HSpace; if ((PeekChar) -eq '}') { Fail 'Trailing comma in inline table' }; continue }
            if ((PeekChar) -eq '}') { $script:Pos++; break }
            Fail 'Expected comma or closing brace'
        }
        if ($Record) { Record-Value $FullPath 'table' '' $start $script:Pos $inlineOrderStart }
        return
    }
    $scanStart = $script:Pos
    while ($script:Pos -lt $script:Text.Length -and $script:Text[$script:Pos] -ne ',' -and $script:Text[$script:Pos] -ne ']' -and $script:Text[$script:Pos] -ne '}' -and $script:Text[$script:Pos] -ne '#' -and $script:Text[$script:Pos] -ne "`r" -and $script:Text[$script:Pos] -ne "`n") { $script:Pos++ }
    $raw = $script:Text.Substring($scanStart,$script:Pos-$scanStart).Trim()
    if ($raw.Length -eq 0) { Fail 'Missing value' }
    $valuePattern = '^(true|false|[+-]?(inf|nan)|[+-]?(0|[1-9](?:_?[0-9])*)(?:\.[0-9](?:_?[0-9])*)?(?:[eE][+-]?[0-9](?:_?[0-9])*)?|0x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*|0o[0-7](?:_?[0-7])*|0b[01](?:_?[01])*|[0-9]{4}-[0-9]{2}-[0-9]{2}(?:[Tt ](?:[0-9]{2}):[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:[Zz]|[+-][0-9]{2}:[0-9]{2})?)?|[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?)$'
    if ($raw -cnotmatch $valuePattern) { Fail 'Invalid TOML value' }
    if ($raw -match '^(\d{4}-|\d{2}:)') { Validate-TomlDate $raw }
    $tokenStart = $script:Text.IndexOf($raw,$scanStart,[StringComparison]::Ordinal)
    $tokenEnd = $tokenStart + $raw.Length
    $kind = 'scalar'; if ($raw -ceq 'true' -or $raw -ceq 'false') { $kind='boolean' }
    if ($Record) { Record-Value $FullPath $kind $raw $tokenStart $tokenEnd }
}
function Parse-Document {
    $script:Pos = 0
    if ($script:Text.Length -gt 0 -and [int]$script:Text[0] -eq 0xFEFF) { $script:Pos = 1 }
    $script:Assignments = [System.Collections.Hashtable]::new([System.StringComparer]::Ordinal); $script:AssignmentPaths = [System.Collections.Hashtable]::new([System.StringComparer]::Ordinal); $script:AssignmentCounter = 0; $script:Tables = [System.Collections.Hashtable]::new([System.StringComparer]::Ordinal); $script:DottedTables = [System.Collections.Hashtable]::new([System.StringComparer]::Ordinal); $script:ArrayScopes = [System.Collections.Hashtable]::new([System.StringComparer]::Ordinal); $script:ArrayId = 0
    $script:TargetCount = 0; $script:TargetValue = $null
    $current = New-Object System.Collections.Generic.List[string]
    while ($script:Pos -lt $script:Text.Length) {
        Skip-HSpace
        if ((PeekChar) -eq '#') { Skip-Comment }
        if (Skip-Newline) { continue }
        if ($script:Pos -ge $script:Text.Length) { break }
        if ((PeekChar) -eq '[') {
            $script:Pos++; $arrayHeader = $false
            if ((PeekChar) -eq '[') { $arrayHeader=$true; $script:Pos++ }
            $parts = Read-KeyPath; Skip-HSpace
            if ((PeekChar) -ne ']') { Fail 'Malformed table header' }; $script:Pos++
            if ($arrayHeader) { if ((PeekChar) -ne ']') { Fail 'Malformed array-table header' }; $script:Pos++ }
            $resolved = New-Object System.Collections.Generic.List[string]; $chosenScope = $null; $bestLength = -1
            foreach ($scopeEntry in $script:ArrayScopes.Values) {
                $scopeRaw = [object[]]$scopeEntry['Raw']
                if ($scopeRaw.Length -gt $parts.Length -or ($arrayHeader -and $scopeRaw.Length -eq $parts.Length)) { continue }
                $prefixMatches = $true
                for ($scopeIndex=0; $scopeIndex -lt $scopeRaw.Length; $scopeIndex++) { if ([string]$scopeRaw[$scopeIndex] -cne [string]$parts[$scopeIndex]) { $prefixMatches=$false; break } }
                if ($prefixMatches -and $scopeRaw.Length -gt $bestLength) { $chosenScope=$scopeEntry; $bestLength=$scopeRaw.Length }
            }
            if ($null -ne $chosenScope) {
                if (-not $arrayHeader -and $bestLength -eq $parts.Length) { Fail 'Table conflicts with array table' }
                foreach ($part in $chosenScope['Scoped']) { [void]$resolved.Add([string]$part) }
                for ($partIndex=$bestLength; $partIndex -lt $parts.Length; $partIndex++) { [void]$resolved.Add([string]$parts[$partIndex]) }
            } else { foreach ($part in $parts) { [void]$resolved.Add([string]$part) } }
            if ($arrayHeader) {
                $rawTableKey = Make-PathKey $parts
                if ($script:Tables.ContainsKey($rawTableKey) -or $script:Tables.ContainsKey((Make-PathKey $resolved.ToArray()))) { Fail 'Array table conflicts with table' }
                if ($script:DottedTables.ContainsKey((Make-PathKey $resolved.ToArray()))) { Fail 'Array table conflicts with dotted key' }
                for ($prefixLength=1; $prefixLength -le $resolved.Count; $prefixLength++) {
                    $prefixKey = Make-PathKey ([object[]]$resolved.ToArray()[0..($prefixLength-1)])
                    if ($script:Assignments.ContainsKey($prefixKey)) { Fail 'Array table conflicts with a value' }
                }
                $script:ArrayId++; [void]$resolved.Add(([char]0).ToString() + 'array-' + $script:ArrayId.ToString())
                $script:ArrayScopes[(Make-PathKey $parts)] = @{ Raw=@($parts); Scoped=@($resolved.ToArray()) }
            }
            $tableKey = Make-PathKey $resolved.ToArray()
            if (-not $arrayHeader -and $script:DottedTables.ContainsKey($tableKey)) { Fail 'Table conflicts with dotted key' }
            for ($prefixLength=1; $prefixLength -le $resolved.Count; $prefixLength++) {
                $prefixKey = Make-PathKey ([object[]]$resolved.ToArray()[0..($prefixLength-1)])
                if ($script:Assignments.ContainsKey($prefixKey)) { Fail 'Table conflicts with a value' }
            }
            if (-not $arrayHeader -and $script:Tables.ContainsKey($tableKey)) { Fail 'Duplicate table header' }
            if (-not $arrayHeader) { $script:Tables[$tableKey]=$true }
            $current = New-Object System.Collections.Generic.List[string]
            foreach ($part in $resolved) { [void]$current.Add([string]$part) }
            Skip-HSpace; if ((PeekChar) -eq '#') { Skip-Comment }
            if ($script:Pos -lt $script:Text.Length -and (PeekChar) -ne "`r" -and (PeekChar) -ne "`n") { Fail 'Trailing data after table header' }
            [void](Skip-Newline); continue
        }
        $relative = Read-KeyPath; $full = New-Object System.Collections.Generic.List[string]
        foreach ($part in $current) { [void]$full.Add([string]$part) }; foreach ($part in $relative) { [void]$full.Add([string]$part) }
        for ($dottedLength=$current.Count + 1; $dottedLength -lt $full.Count; $dottedLength++) { $dottedKey = Make-PathKey ([object[]]$full.ToArray()[0..($dottedLength-1)]); $script:DottedTables[$dottedKey]=$true }
        Skip-HSpace; if ((PeekChar) -ne '=') { Fail 'Expected equals sign' }; $script:Pos++
        Parse-Value $full.ToArray()
        Skip-HSpace; if ((PeekChar) -eq '#') { Skip-Comment }
        if ($script:Pos -lt $script:Text.Length -and (PeekChar) -ne "`r" -and (PeekChar) -ne "`n") { Fail 'Trailing data after value' }
        [void](Skip-Newline)
    }
}

try {
    if ($args.Count -lt 1) { Fail 'ROOT argument is required' }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootArgument)) { Fail 'ROOT must be a directory path' }
    $rootPath = [IO.Path]::GetFullPath($rootArgument)
    if (-not [IO.Directory]::Exists($rootPath)) { Fail 'ROOT directory does not exist' }
    $rootInfo = New-Object IO.DirectoryInfo($rootPath)
    if (($rootInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'ROOT must not be a link' }
    $targetPath = [IO.Path]::Combine($rootPath,'monitor.toml')
    if (-not [IO.File]::Exists($targetPath)) { Fail 'monitor.toml is missing' }
    $fileInfo = New-Object IO.FileInfo($targetPath)
    if (($fileInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or ($fileInfo.Attributes -band [IO.FileAttributes]::Directory) -ne 0) { Fail 'monitor.toml must be a regular file' }
    $bytes = [IO.File]::ReadAllBytes($targetPath)
    $utf8 = New-Object System.Text.UTF8Encoding($false,$true)
    $script:Text = $utf8.GetString($bytes)
    $script:TargetKey = Make-PathKey @('delivery','alerts','enabled')
    Parse-Document
    if ($script:TargetCount -ne 1) { Fail 'delivery.alerts.enabled is missing or duplicated' }
    if ($script:TargetValue['Kind'] -cne 'boolean') { Fail 'delivery.alerts.enabled must be a boolean' }
    if ($script:TargetValue['Value'] -ceq 'true') { Fail 'delivery.alerts.enabled is already true' }
    if ($script:TargetValue['Value'] -cne 'false') { Fail 'Invalid boolean value' }
    $startOffset = [int]$script:TargetValue['Start']; $endOffset = [int]$script:TargetValue['End']
    $updatedText = $script:Text.Substring(0,$startOffset) + 'true' + $script:Text.Substring($endOffset)
    [IO.File]::WriteAllBytes($targetPath,$utf8.GetBytes($updatedText))
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
