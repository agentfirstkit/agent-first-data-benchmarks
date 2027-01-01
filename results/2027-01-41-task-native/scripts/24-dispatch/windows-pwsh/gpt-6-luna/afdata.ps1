class JsonNumber {
    [string] $Text
    JsonNumber([string] $text) { $this.Text = $text }
}

class StrictJsonParser {
    [string] $Text
    [int] $Index
    [int] $Depth

    StrictJsonParser([string] $text) {
        $this.Text = $text
        $this.Index = 0
        $this.Depth = 0
    }

    [object] Parse() {
        $this.SkipSpace()
        $value = $this.ParseValue()
        $this.SkipSpace()
        if ($this.Index -ne $this.Text.Length) { throw 'Trailing characters in JSON.' }
        return $value
    }

    [void] SkipSpace() {
        while ($this.Index -lt $this.Text.Length) {
            $c = $this.Text[$this.Index]
            if ($c -eq ' ' -or $c -eq "`t" -or $c -eq "`r" -or $c -eq "`n") { $this.Index++ }
            else { break }
        }
    }

    [object] ParseValue() {
        if ($this.Index -ge $this.Text.Length) { throw 'Unexpected end of JSON.' }
        $c = $this.Text[$this.Index]
        if ($c -eq '{') { return $this.ParseObject() }
        if ($c -eq '[') { return $this.ParseArray() }
        if ($c -eq '"') { return $this.ParseString() }
        if ($c -eq 't') { $this.ReadLiteral('true'); return $true }
        if ($c -eq 'f') { $this.ReadLiteral('false'); return $false }
        if ($c -eq 'n') { $this.ReadLiteral('null'); return $null }
        if ($c -eq '-' -or ($c -ge '0' -and $c -le '9')) { return $this.ParseNumber() }
        throw 'Invalid JSON value.'
    }

    [void] EnterContainer() {
        $this.Depth++
        if ($this.Depth -gt 256) { throw 'JSON nesting is too deep.' }
    }

    [object] ParseObject() {
        $this.EnterContainer()
        $this.Index++
        $result = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
        $this.SkipSpace()
        if ($this.Index -lt $this.Text.Length -and $this.Text[$this.Index] -eq '}') {
            $this.Index++
            $this.Depth--
            return $result
        }
        while ($true) {
            if ($this.Index -ge $this.Text.Length -or $this.Text[$this.Index] -ne '"') { throw 'Expected an object key.' }
            $key = $this.ParseString()
            if ($result.ContainsKey($key)) { throw 'Duplicate decoded JSON object key.' }
            $this.SkipSpace()
            if ($this.Index -ge $this.Text.Length -or $this.Text[$this.Index] -ne ':') { throw 'Expected colon after object key.' }
            $this.Index++
            $this.SkipSpace()
            $value = $this.ParseValue()
            $result.Add($key, $value)
            $this.SkipSpace()
            if ($this.Index -ge $this.Text.Length) { throw 'Unterminated JSON object.' }
            $c = $this.Text[$this.Index]
            if ($c -eq '}') { $this.Index++; $this.Depth--; return $result }
            if ($c -ne ',') { throw 'Expected comma in JSON object.' }
            $this.Index++
            $this.SkipSpace()
        }
        throw 'Invalid JSON object.'
    }

    [object] ParseArray() {
        $this.EnterContainer()
        $this.Index++
        $result = [System.Collections.ArrayList]::new()
        $this.SkipSpace()
        if ($this.Index -lt $this.Text.Length -and $this.Text[$this.Index] -eq ']') {
            $this.Index++
            $this.Depth--
            return $result
        }
        while ($true) {
            $value = $this.ParseValue()
            [void]$result.Add($value)
            $this.SkipSpace()
            if ($this.Index -ge $this.Text.Length) { throw 'Unterminated JSON array.' }
            $c = $this.Text[$this.Index]
            if ($c -eq ']') { $this.Index++; $this.Depth--; return $result }
            if ($c -ne ',') { throw 'Expected comma in JSON array.' }
            $this.Index++
            $this.SkipSpace()
        }
        throw 'Invalid JSON array.'
    }

    [string] ParseString() {
        $this.Index++
        $builder = [System.Text.StringBuilder]::new()
        while ($this.Index -lt $this.Text.Length) {
            $c = $this.Text[$this.Index]
            $this.Index++
            if ($c -eq '"') { return $builder.ToString() }
            if ([int]$c -lt 0x20) { throw 'Unescaped control character in JSON string.' }
            if ($c -eq '\') {
                if ($this.Index -ge $this.Text.Length) { throw 'Incomplete JSON escape.' }
                $esc = $this.Text[$this.Index]
                $this.Index++
                switch ([int]$esc) {
                    34 { [void]$builder.Append('"') }
                    92 { [void]$builder.Append('\') }
                    47 { [void]$builder.Append('/') }
                    98 { [void]$builder.Append([char]8) }
                    102 { [void]$builder.Append([char]12) }
                    110 { [void]$builder.Append("`n") }
                    114 { [void]$builder.Append("`r") }
                    116 { [void]$builder.Append("`t") }
                    117 {
                        $unit = $this.ReadHexUnit()
                        if ([char]::IsHighSurrogate($unit)) {
                            if ($this.Index + 1 -ge $this.Text.Length -or $this.Text[$this.Index] -ne '\' -or $this.Text[$this.Index + 1] -ne 'u') { throw 'Unpaired high surrogate in JSON string.' }
                            $this.Index += 2
                            $low = $this.ReadHexUnit()
                            if (-not [char]::IsLowSurrogate($low)) { throw 'Invalid surrogate pair in JSON string.' }
                            [void]$builder.Append($unit)
                            [void]$builder.Append($low)
                        }
                        elseif ([char]::IsLowSurrogate($unit)) { throw 'Unpaired low surrogate in JSON string.' }
                        else { [void]$builder.Append($unit) }
                    }
                    default { throw 'Invalid JSON escape.' }
                }
                continue
            }
            if ([char]::IsHighSurrogate($c)) {
                if ($this.Index -ge $this.Text.Length -or -not [char]::IsLowSurrogate($this.Text[$this.Index])) { throw 'Unpaired high surrogate in JSON string.' }
                [void]$builder.Append($c)
                [void]$builder.Append($this.Text[$this.Index])
                $this.Index++
                continue
            }
            if ([char]::IsLowSurrogate($c)) { throw 'Unpaired low surrogate in JSON string.' }
            [void]$builder.Append($c)
        }
        throw 'Unterminated JSON string.'
    }

    [char] ReadHexUnit() {
        if ($this.Index + 4 -gt $this.Text.Length) { throw 'Incomplete Unicode escape.' }
        $value = 0
        for ($offset = 0; $offset -lt 4; $offset++) {
            $c = $this.Text[$this.Index + $offset]
            $digit = -1
            if ($c -ge '0' -and $c -le '9') { $digit = [int]$c - [int][char]'0' }
            elseif ($c -ge 'a' -and $c -le 'f') { $digit = [int]$c - [int][char]'a' + 10 }
            elseif ($c -ge 'A' -and $c -le 'F') { $digit = [int]$c - [int][char]'A' + 10 }
            if ($digit -lt 0) { throw 'Invalid Unicode escape.' }
            $value = ($value * 16) + $digit
        }
        $this.Index += 4
        return [char]$value
    }

    [void] ReadLiteral([string] $literal) {
        if ($this.Index + $literal.Length -gt $this.Text.Length -or $this.Text.Substring($this.Index, $literal.Length) -cne $literal) { throw 'Invalid JSON literal.' }
        $this.Index += $literal.Length
    }

    [object] ParseNumber() {
        $start = $this.Index
        if ($this.Text[$this.Index] -eq '-') { $this.Index++ }
        if ($this.Index -ge $this.Text.Length) { throw 'Invalid JSON number.' }
        if ($this.Text[$this.Index] -eq '0') {
            $this.Index++
            if ($this.Index -lt $this.Text.Length -and $this.Text[$this.Index] -ge '0' -and $this.Text[$this.Index] -le '9') { throw 'Leading zero in JSON number.' }
        }
        else {
            if ($this.Text[$this.Index] -lt '1' -or $this.Text[$this.Index] -gt '9') { throw 'Invalid JSON number.' }
            while ($this.Index -lt $this.Text.Length -and $this.Text[$this.Index] -ge '0' -and $this.Text[$this.Index] -le '9') { $this.Index++ }
        }
        if ($this.Index -lt $this.Text.Length -and $this.Text[$this.Index] -eq '.') {
            $this.Index++
            $fractionStart = $this.Index
            while ($this.Index -lt $this.Text.Length -and $this.Text[$this.Index] -ge '0' -and $this.Text[$this.Index] -le '9') { $this.Index++ }
            if ($fractionStart -eq $this.Index) { throw 'Invalid JSON fraction.' }
        }
        if ($this.Index -lt $this.Text.Length -and ($this.Text[$this.Index] -eq 'e' -or $this.Text[$this.Index] -eq 'E')) {
            $this.Index++
            if ($this.Index -lt $this.Text.Length -and ($this.Text[$this.Index] -eq '+' -or $this.Text[$this.Index] -eq '-')) { $this.Index++ }
            $exponentStart = $this.Index
            while ($this.Index -lt $this.Text.Length -and $this.Text[$this.Index] -ge '0' -and $this.Text[$this.Index] -le '9') { $this.Index++ }
            if ($exponentStart -eq $this.Index) { throw 'Invalid JSON exponent.' }
        }
        return [JsonNumber]::new($this.Text.Substring($start, $this.Index - $start))
    }
}

function Get-ScalarCodePoint {
    param([string] $Value, [int] $Offset, [ref] $NextOffset)
    $first = [int][char]$Value[$Offset]
    if ($first -ge 0xD800 -and $first -le 0xDBFF) {
        $second = [int][char]$Value[$Offset + 1]
        $NextOffset.Value = $Offset + 2
        return (0x10000 + (($first - 0xD800) * 0x400) + ($second - 0xDC00))
    }
    $NextOffset.Value = $Offset + 1
    return $first
}

function Compare-ScalarStrings {
    param([string] $Left, [string] $Right)
    $leftOffset = 0
    $rightOffset = 0
    while ($leftOffset -lt $Left.Length -and $rightOffset -lt $Right.Length) {
        $nextLeft = 0
        $nextRight = 0
        $leftPoint = Get-ScalarCodePoint -Value $Left -Offset $leftOffset -NextOffset ([ref]$nextLeft)
        $rightPoint = Get-ScalarCodePoint -Value $Right -Offset $rightOffset -NextOffset ([ref]$nextRight)
        if ($leftPoint -lt $rightPoint) { return -1 }
        if ($leftPoint -gt $rightPoint) { return 1 }
        $leftOffset = $nextLeft
        $rightOffset = $nextRight
    }
    if ($leftOffset -lt $Left.Length) { return 1 }
    if ($rightOffset -lt $Right.Length) { return -1 }
    return 0
}

function ConvertTo-JsonStringLiteral {
    param([string] $Value)
    $builder = [System.Text.StringBuilder]::new()
    [void]$builder.Append('"')
    for ($offset = 0; $offset -lt $Value.Length; $offset++) {
        $c = $Value[$offset]
        $codePoint = [int]$c
        if ($codePoint -eq 34) { [void]$builder.Append('\"'); continue }
        if ($codePoint -eq 92) { [void]$builder.Append('\\'); continue }
        if ($codePoint -eq 8) { [void]$builder.Append('\b'); continue }
        if ($codePoint -eq 9) { [void]$builder.Append('\t'); continue }
        if ($codePoint -eq 10) { [void]$builder.Append('\n'); continue }
        if ($codePoint -eq 12) { [void]$builder.Append('\f'); continue }
        if ($codePoint -eq 13) { [void]$builder.Append('\r'); continue }
        if ([int]$c -lt 0x20) {
            [void]$builder.Append('\u')
            [void]$builder.Append(([int]$c).ToString('x4',[Globalization.CultureInfo]::InvariantCulture))
        }
        elseif ([char]::IsHighSurrogate($c)) {
            [void]$builder.Append($c)
            [void]$builder.Append($Value[$offset + 1])
            $offset++
        }
        else { [void]$builder.Append($c) }
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Assert-RegularFile {
    param([string] $Path)
    if (-not [System.IO.File]::Exists($Path)) { throw "Required file is missing: $Path" }
    $attributes = [System.IO.File]::GetAttributes($Path)
    if (($attributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or ($attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Expected a regular file: $Path" }
}

$tempPath = $null
$backupPath = $null
$tempCreated = $false
$backupCreated = $false
try {
    if ($args.Count -ne 1) { throw 'Expected exactly one positional ROOT argument.' }
    $rootArg = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArg)) { throw 'ROOT must not be empty.' }
    $rootPath = [System.IO.Path]::GetFullPath($rootArg)
    if (-not [System.IO.Directory]::Exists($rootPath)) { throw 'ROOT must be an existing directory.' }
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'ROOT must not be a link.' }

    $gatePath = [System.IO.Path]::Combine($rootPath, 'gate.jsonl')
    $groupsPath = [System.IO.Path]::Combine($rootPath, 'groups.json')
    $routePath = [System.IO.Path]::Combine($rootPath, 'route.json')
    Assert-RegularFile -Path $gatePath
    Assert-RegularFile -Path $groupsPath
    if ([System.IO.Directory]::Exists($routePath)) { throw 'route.json must not be a directory.' }
    if ([System.IO.File]::Exists($routePath)) {
        $routeAttributes = [System.IO.File]::GetAttributes($routePath)
        if (($routeAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'route.json must not be a link.' }
    }

    $gateOutput = @(& afdata query --from-events $gatePath --result --raw)
    $gateExitCode = $LASTEXITCODE
    if ($gateExitCode -ne 0) { throw 'gate.jsonl is not a valid result-only protocol invocation.' }
    $gateJsonText = [string]::Join("`n", [string[]]$gateOutput)
    $gatePayloads = ([StrictJsonParser]::new($gateJsonText)).Parse()
    if (-not ($gatePayloads -is [System.Collections.ArrayList]) -or $gatePayloads.Count -ne 1) { throw 'Gate must contain exactly one result payload.' }
    $gateResult = $gatePayloads[0]
    if (-not ($gateResult -is [System.Collections.Generic.Dictionary[string,object]])) { throw 'Gate result must be an object.' }
    if (-not $gateResult.ContainsKey('ready') -or -not ($gateResult['ready'] -is [bool]) -or $gateResult['ready'] -ne $true) { throw 'Gate result.ready must be boolean true.' }

    $groupsOutput = @(& afdata read $groupsPath --raw --require-type array --reveal-secret)
    $groupsExitCode = $LASTEXITCODE
    if ($groupsExitCode -ne 0) { throw 'groups.json must contain a valid JSON array.' }
    $groupsJsonText = [string]::Join("`n", [string[]]$groupsOutput)
    $groupsValue = ([StrictJsonParser]::new($groupsJsonText)).Parse()
    if (-not ($groupsValue -is [System.Collections.ArrayList])) { throw 'groups.json root must be an array.' }

    $uniqueNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $names = [System.Collections.Generic.List[string]]::new()
    foreach ($group in $groupsValue) {
        if (-not ($group -is [System.Collections.Generic.Dictionary[string,object]])) { throw 'Every group must be an object.' }
        if (-not $group.ContainsKey('members') -or -not ($group['members'] -is [System.Collections.ArrayList])) { throw 'Every group must have a members array.' }
        foreach ($member in $group['members']) {
            if (-not ($member -is [System.Collections.Generic.Dictionary[string,object]])) { throw 'Every member must be an object.' }
            if (-not $member.ContainsKey('enabled') -or -not ($member['enabled'] -is [bool])) { throw 'Every member must have a boolean enabled field.' }
            if ($member['enabled'] -eq $true) {
                if (-not $member.ContainsKey('primary') -or -not ($member['primary'] -is [bool])) { throw 'Every enabled member must have a boolean primary field.' }
                if (-not $member.ContainsKey('name') -or -not ($member['name'] -is [string]) -or $member['name'].Length -eq 0) { throw 'Every enabled member must have a nonempty string name.' }
                if ($member['primary'] -eq $true -and $uniqueNames.Add($member['name'])) { $names.Add($member['name']) }
            }
        }
    }
    if ($names.Count -ne 2) { throw 'Exactly two distinct enabled primary names are required.' }
    if ((Compare-ScalarStrings -Left $names[0] -Right $names[1]) -gt 0) {
        $swapName = $names[0]
        $names[0] = $names[1]
        $names[1] = $swapName
    }

    $routeText = '[' + (ConvertTo-JsonStringLiteral -Value $names[0]) + ',' + (ConvertTo-JsonStringLiteral -Value $names[1]) + ']'
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false, $true)
    $routeBytes = $utf8NoBom.GetBytes($routeText)

    do {
        $tempName = '.route.' + [Guid]::NewGuid().ToString('N') + '.tmp'
        $tempPath = [System.IO.Path]::Combine($rootPath, $tempName)
    } while ([System.IO.File]::Exists($tempPath) -or [System.IO.Directory]::Exists($tempPath))
    $stream = [System.IO.File]::Open($tempPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    $tempCreated = $true
    try {
        $stream.Write($routeBytes, 0, $routeBytes.Length)
        $stream.Flush($true)
    }
    finally { $stream.Dispose() }

    if ([System.IO.File]::Exists($routePath)) {
        do {
            $backupName = '.route.' + [Guid]::NewGuid().ToString('N') + '.bak'
            $backupPath = [System.IO.Path]::Combine($rootPath, $backupName)
        } while ([System.IO.File]::Exists($backupPath) -or [System.IO.Directory]::Exists($backupPath))
        [System.IO.File]::Replace($tempPath, $routePath, $backupPath, $true)
        $tempCreated = $false
        $backupCreated = $true
        try { [System.IO.File]::Delete($backupPath) }
        catch {
            [System.IO.File]::Replace($backupPath, $routePath, $tempPath, $true)
            $backupCreated = $false
            $tempCreated = $true
            [System.IO.File]::Delete($tempPath)
            $tempCreated = $false
            $tempPath = $null
            $backupPath = $null
            throw
        }
        $backupCreated = $false
        $backupPath = $null
    }
    else {
        [System.IO.File]::Move($tempPath, $routePath)
        $tempCreated = $false
    }
    $tempPath = $null
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    if ($backupCreated -and $backupPath -ne $null -and [System.IO.File]::Exists($backupPath)) {
        try {
            if ([System.IO.File]::Exists($routePath) -and $tempPath -ne $null) {
                [System.IO.File]::Replace($backupPath, $routePath, $tempPath, $true)
                $backupCreated = $false
                $tempCreated = $true
                if ([System.IO.File]::Exists($tempPath)) { [System.IO.File]::Delete($tempPath); $tempCreated = $false }
            }
        } catch { }
    }
    if ($tempCreated -and $tempPath -ne $null -and [System.IO.File]::Exists($tempPath)) {
        try { [System.IO.File]::Delete($tempPath) } catch { }
    }
    exit 1
}
