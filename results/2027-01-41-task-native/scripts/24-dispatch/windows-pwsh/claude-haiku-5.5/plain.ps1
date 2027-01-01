$ErrorActionPreference = 'Stop'

# ---- strict JSON reader (decodes keys, rejects duplicate keys) ----
$script:JNull = New-Object psobject
$script:JText = ''
$script:JPos = 0

function Get-JChar {
    if ($script:JPos -lt $script:JText.Length) { return [string]$script:JText[$script:JPos] }
    return [string][char]0
}

function Skip-JWhitespace {
    while ($script:JPos -lt $script:JText.Length) {
        $n = [int][char]$script:JText[$script:JPos]
        if ($n -eq 32 -or $n -eq 9 -or $n -eq 10 -or $n -eq 13) { $script:JPos++ } else { break }
    }
}

function Test-JDigit([string]$c) {
    if ($c.Length -ne 1) { return $false }
    $n = [int][char]$c
    return ($n -ge 48 -and $n -le 57)
}

function Read-JLiteral([string]$word, $value) {
    $end = $script:JPos + $word.Length
    if ($end -le $script:JText.Length -and $script:JText.Substring($script:JPos, $word.Length) -ceq $word) {
        $script:JPos = $end
        return $value
    }
    throw 'JSON: invalid literal'
}

function Read-JString {
    $t = $script:JText
    $p = $script:JPos
    if ($p -ge $t.Length -or [string]$t[$p] -cne '"') { throw 'JSON: expected string' }
    $p++
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($p -ge $t.Length) { throw 'JSON: unterminated string' }
        $c = [string]$t[$p]
        $code = [int][char]$t[$p]
        if ($c -ceq '"') { $p++; break }
        if ($code -lt 32) { throw 'JSON: control character in string' }
        if ($c -ceq '\') {
            if ($p + 1 -ge $t.Length) { throw 'JSON: bad escape' }
            $e = [string]$t[$p + 1]
            $p += 2
            if ($e -ceq '"') { [void]$sb.Append('"') }
            elseif ($e -ceq '\') { [void]$sb.Append('\') }
            elseif ($e -ceq '/') { [void]$sb.Append('/') }
            elseif ($e -ceq 'b') { [void]$sb.Append([char]8) }
            elseif ($e -ceq 'f') { [void]$sb.Append([char]12) }
            elseif ($e -ceq 'n') { [void]$sb.Append([char]10) }
            elseif ($e -ceq 'r') { [void]$sb.Append([char]13) }
            elseif ($e -ceq 't') { [void]$sb.Append([char]9) }
            elseif ($e -ceq 'u') {
                if ($p + 4 -gt $t.Length) { throw 'JSON: bad unicode escape' }
                $hex = $t.Substring($p, 4)
                if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { throw 'JSON: bad unicode escape' }
                [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                $p += 4
            }
            else { throw 'JSON: bad escape' }
        }
        else { [void]$sb.Append($c); $p++ }
    }
    $script:JPos = $p
    return $sb.ToString()
}

function Read-JNumber {
    $t = $script:JText
    $start = $script:JPos
    $p = $start
    if ([string]$t[$p] -ceq '-') { $p++ }
    if ($p -ge $t.Length) { throw 'JSON: invalid number' }
    if ([string]$t[$p] -ceq '0') { $p++ }
    elseif (Test-JDigit ([string]$t[$p])) {
        while ($p -lt $t.Length -and (Test-JDigit ([string]$t[$p]))) { $p++ }
    }
    else { throw 'JSON: invalid number' }
    if ($p -lt $t.Length -and [string]$t[$p] -ceq '.') {
        $p++
        $d = $p
        while ($p -lt $t.Length -and (Test-JDigit ([string]$t[$p]))) { $p++ }
        if ($p -eq $d) { throw 'JSON: invalid number' }
    }
    if ($p -lt $t.Length -and ([string]$t[$p] -ceq 'e' -or [string]$t[$p] -ceq 'E')) {
        $p++
        if ($p -lt $t.Length -and ([string]$t[$p] -ceq '+' -or [string]$t[$p] -ceq '-')) { $p++ }
        $d = $p
        while ($p -lt $t.Length -and (Test-JDigit ([string]$t[$p]))) { $p++ }
        if ($p -eq $d) { throw 'JSON: invalid number' }
    }
    $raw = $t.Substring($start, $p - $start)
    $script:JPos = $p
    $num = [double]0
    if (-not [double]::TryParse($raw, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$num)) {
        $num = [double]::PositiveInfinity
    }
    return $num
}

function Read-JValue {
    Skip-JWhitespace
    if ($script:JPos -ge $script:JText.Length) { throw 'JSON: unexpected end of input' }
    $c = [string]$script:JText[$script:JPos]
    if ($c -ceq '{') { return ,(Read-JObject) }
    if ($c -ceq '[') { return ,(Read-JArray) }
    if ($c -ceq '"') { return (Read-JString) }
    if ($c -ceq 't') { return (Read-JLiteral 'true' $true) }
    if ($c -ceq 'f') { return (Read-JLiteral 'false' $false) }
    if ($c -ceq 'n') { return (Read-JLiteral 'null' $script:JNull) }
    if ($c -ceq '-' -or (Test-JDigit $c)) { return (Read-JNumber) }
    throw 'JSON: unexpected character'
}

function Read-JArray {
    $script:JPos++
    $list = New-Object 'System.Collections.Generic.List[object]'
    Skip-JWhitespace
    if ((Get-JChar) -ceq ']') { $script:JPos++; return ,$list }
    while ($true) {
        $item = Read-JValue
        $list.Add($item)
        Skip-JWhitespace
        $c = Get-JChar
        if ($c -ceq ',') { $script:JPos++ }
        elseif ($c -ceq ']') { $script:JPos++; break }
        else { throw 'JSON: expected comma or closing bracket' }
    }
    return ,$list
}

function Read-JObject {
    $script:JPos++
    $dict = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    Skip-JWhitespace
    if ((Get-JChar) -ceq '}') { $script:JPos++; return ,$dict }
    while ($true) {
        Skip-JWhitespace
        if ((Get-JChar) -cne '"') { throw 'JSON: expected key' }
        $key = Read-JString
        Skip-JWhitespace
        if ((Get-JChar) -cne ':') { throw 'JSON: expected colon' }
        $script:JPos++
        $value = Read-JValue
        if ($dict.ContainsKey($key)) { throw 'JSON: duplicate key' }
        $dict.Add($key, $value)
        Skip-JWhitespace
        $c = Get-JChar
        if ($c -ceq ',') { $script:JPos++ }
        elseif ($c -ceq '}') { $script:JPos++; break }
        else { throw 'JSON: expected comma or closing brace' }
    }
    return ,$dict
}

function Read-JDocument([string]$text) {
    $script:JText = $text
    $script:JPos = 0
    $value = Read-JValue
    Skip-JWhitespace
    if ($script:JPos -ne $script:JText.Length) { throw 'JSON: trailing data' }
    return ,$value
}

# ---- file helpers ----
function Assert-RegularFile([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { throw "missing file: $path" }
    $item = Get-Item -LiteralPath $path -Force
    if ($item.PSIsContainer) { throw "not a regular file: $path" }
    if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw "link not allowed: $path" }
}

function Read-Utf8Text([string]$path) {
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $enc.GetString($bytes)
    if ($text.Length -gt 0 -and [int][char]$text[0] -eq 0xFEFF) { $text = $text.Substring(1) }
    return $text
}

function Get-CodePoints([string]$s) {
    $list = New-Object 'System.Collections.Generic.List[int]'
    $i = 0
    while ($i -lt $s.Length) {
        $c = [int][char]$s[$i]
        if ($c -ge 0xD800 -and $c -le 0xDBFF -and ($i + 1) -lt $s.Length) {
            $d = [int][char]$s[$i + 1]
            if ($d -ge 0xDC00 -and $d -le 0xDFFF) {
                $list.Add(0x10000 + (($c - 0xD800) -shl 10) + ($d - 0xDC00))
                $i += 2
                continue
            }
        }
        $list.Add($c)
        $i++
    }
    return ,$list
}

function Compare-CodePoints([string]$x, [string]$y) {
    $cx = Get-CodePoints $x
    $cy = Get-CodePoints $y
    $n = [Math]::Min($cx.Count, $cy.Count)
    for ($i = 0; $i -lt $n; $i++) {
        if ($cx[$i] -lt $cy[$i]) { return -1 }
        if ($cx[$i] -gt $cy[$i]) { return 1 }
    }
    if ($cx.Count -lt $cy.Count) { return -1 }
    if ($cx.Count -gt $cy.Count) { return 1 }
    return 0
}

function ConvertTo-JsonStringLiteral([string]$s) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    for ($i = 0; $i -lt $s.Length; $i++) {
        $c = $s[$i]
        $n = [int][char]$c
        if ($n -eq 34) { [void]$sb.Append('\"') }
        elseif ($n -eq 92) { [void]$sb.Append('\\') }
        elseif ($n -eq 8) { [void]$sb.Append('\b') }
        elseif ($n -eq 12) { [void]$sb.Append('\f') }
        elseif ($n -eq 10) { [void]$sb.Append('\n') }
        elseif ($n -eq 13) { [void]$sb.Append('\r') }
        elseif ($n -eq 9) { [void]$sb.Append('\t') }
        elseif ($n -lt 32) { [void]$sb.Append('\u' + $n.ToString('x4')) }
        else { [void]$sb.Append($c) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

# ---- main ----
try {
    if ($args.Count -ne 1) { throw 'usage: solution.ps1 ROOT' }
    $rootArg = [string]$args[0]
    if ($rootArg.Length -eq 0) { throw 'empty ROOT' }

    $base = (Get-Location).ProviderPath
    $root = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($base, $rootArg))
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { throw 'ROOT is not a directory' }
    $rootItem = Get-Item -LiteralPath $root -Force
    if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'ROOT must not be a link' }

    $gatePath = [System.IO.Path]::Combine($root, 'gate.jsonl')
    $groupsPath = [System.IO.Path]::Combine($root, 'groups.json')
    $routePath = [System.IO.Path]::Combine($root, 'route.json')
    Assert-RegularFile $gatePath
    Assert-RegularFile $groupsPath
    $existingRoute = Get-Item -LiteralPath $routePath -Force -ErrorAction SilentlyContinue
    if ($existingRoute) { Assert-RegularFile $routePath }

    # gate.jsonl: LF / CRLF / unterminated last line; no trimming of spaces
    $gateText = Read-Utf8Text $gatePath
    $parts = $gateText.Split([char]10)
    $lineCount = $parts.Length
    if ($parts[$lineCount - 1] -ceq '') { $lineCount-- }
    if ($lineCount -eq 0) { throw 'gate.jsonl has no records' }

    $resultReady = $false
    for ($i = 0; $i -lt $lineCount; $i++) {
        $line = $parts[$i]
        if ($line.Length -gt 0 -and [int][char]$line[$line.Length - 1] -eq 13) {
            $line = $line.Substring(0, $line.Length - 1)
        }
        $record = Read-JDocument $line
        if ($record -isnot [System.Collections.Generic.Dictionary[string,object]]) { throw 'gate record is not an object' }
        if ($record.Count -ne 2 -or -not $record.ContainsKey('kind')) { throw 'gate record must have exactly kind and payload' }
        $kind = $record['kind']
        if ($kind -isnot [string]) { throw 'gate kind is not a string' }
        if (-not $record.ContainsKey($kind)) { throw 'gate payload missing' }
        $payload = $record[$kind]
        if ($payload -isnot [System.Collections.Generic.Dictionary[string,object]]) { throw 'gate payload is not an object' }
        $isLast = ($i -eq $lineCount - 1)
        if ($kind -ceq 'log' -or $kind -ceq 'progress') {
            if ($isLast) { throw 'gate must end with a result record' }
        }
        elseif ($kind -ceq 'result') {
            if (-not $isLast) { throw 'result must be the final record' }
            if (-not $payload.ContainsKey('ready') -or $payload['ready'] -isnot [bool] -or -not $payload['ready']) {
                throw 'result.ready is not boolean true'
            }
            $resultReady = $true
        }
        else { throw "unknown gate kind" }
    }
    if (-not $resultReady) { throw 'no result record' }

    # groups.json
    $groups = Read-JDocument (Read-Utf8Text $groupsPath)
    if ($groups -isnot [System.Collections.Generic.List[object]]) { throw 'groups.json must be an array' }
    $qualifying = New-Object 'System.Collections.Generic.List[string]'
    foreach ($group in $groups) {
        if ($group -isnot [System.Collections.Generic.Dictionary[string,object]]) { throw 'group is not an object' }
        if (-not $group.ContainsKey('members')) { throw 'group has no members' }
        $members = $group['members']
        if ($members -isnot [System.Collections.Generic.List[object]]) { throw 'members is not an array' }
        foreach ($member in $members) {
            if ($member -isnot [System.Collections.Generic.Dictionary[string,object]]) { throw 'member is not an object' }
            if (-not $member.ContainsKey('enabled') -or $member['enabled'] -isnot [bool]) { throw 'enabled is not boolean' }
            if ($member['enabled']) {
                if (-not $member.ContainsKey('primary') -or $member['primary'] -isnot [bool]) { throw 'primary is not boolean' }
                if (-not $member.ContainsKey('name') -or $member['name'] -isnot [string] -or $member['name'].Length -eq 0) {
                    throw 'name is not a nonempty string'
                }
                if ($member['primary']) { $qualifying.Add($member['name']) }
            }
        }
    }

    $distinct = New-Object 'System.Collections.Generic.List[string]'
    foreach ($name in $qualifying) {
        $seen = $false
        foreach ($existing in $distinct) {
            if ([string]::Equals($existing, $name)) { $seen = $true }
        }
        if (-not $seen) { $distinct.Add($name) }
    }
    if ($distinct.Count -ne 2) { throw "expected exactly two distinct primary names, found $($distinct.Count)" }

    $first = $distinct[0]
    $second = $distinct[1]
    if ((Compare-CodePoints $first $second) -gt 0) { $tmp = $first; $first = $second; $second = $tmp }

    $json = '[' + (ConvertTo-JsonStringLiteral $first) + ',' + (ConvertTo-JsonStringLiteral $second) + ']'
    $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $outBytes = $utf8.GetBytes($json)
    [System.IO.File]::WriteAllBytes($routePath, $outBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
