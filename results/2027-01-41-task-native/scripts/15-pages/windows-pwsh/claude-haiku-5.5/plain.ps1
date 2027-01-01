$ErrorActionPreference = 'Stop'

# Positional arguments only: ROOT. No param block, so leading dashes are safe.
$script:CliArgs = @($args)

$script:Text = ''
$script:Pos = 0
$script:Len = 0
$script:NumRe = New-Object System.Text.RegularExpressions.Regex -ArgumentList '\G-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?'

function Fail-Run([string]$Message) {
    throw ('solution: ' + $Message)
}

function Peek-Code {
    if ($script:Pos -ge $script:Len) { return -1 }
    return [int][char]$script:Text[$script:Pos]
}

function Skip-Ws {
    while ($script:Pos -lt $script:Len) {
        $code = [int][char]$script:Text[$script:Pos]
        if ($code -eq 32 -or $code -eq 9 -or $code -eq 10 -or $code -eq 13) {
            $script:Pos++
        } else {
            break
        }
    }
}

function Read-Literal([string]$Word) {
    if (($script:Pos + $Word.Length) -gt $script:Len) { Fail-Run 'bad literal' }
    if ([string]::CompareOrdinal($script:Text, $script:Pos, $Word, 0, $Word.Length) -ne 0) { Fail-Run 'bad literal' }
    $script:Pos += $Word.Length
}

function Read-Number {
    $m = $script:NumRe.Match($script:Text, $script:Pos)
    if (-not $m.Success) { Fail-Run 'bad number' }
    $script:Pos += $m.Length
    return [pscustomobject]@{ Num = $m.Value }
}

function Read-String {
    $script:Pos++
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        $code = Peek-Code
        if ($code -lt 0) { Fail-Run 'unterminated string' }
        if ($code -eq 34) {
            $script:Pos++
            return $sb.ToString()
        }
        if ($code -lt 32) { Fail-Run 'control character in string' }
        if ($code -eq 92) {
            $script:Pos++
            $esc = Peek-Code
            if ($esc -lt 0) { Fail-Run 'bad escape' }
            $script:Pos++
            switch ($esc) {
                34 { [void]$sb.Append('"') }
                92 { [void]$sb.Append('\') }
                47 { [void]$sb.Append('/') }
                98 { [void]$sb.Append([char]8) }
                102 { [void]$sb.Append([char]12) }
                110 { [void]$sb.Append([char]10) }
                114 { [void]$sb.Append([char]13) }
                116 { [void]$sb.Append([char]9) }
                117 {
                    if (($script:Pos + 4) -gt $script:Len) { Fail-Run 'bad unicode escape' }
                    $hex = $script:Text.Substring($script:Pos, 4)
                    if ($hex -cnotmatch '^[0-9A-Fa-f]{4}$') { Fail-Run 'bad unicode escape' }
                    [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                    $script:Pos += 4
                }
                default { Fail-Run 'bad escape' }
            }
        } else {
            [void]$sb.Append([char]$code)
            $script:Pos++
        }
    }
}

function Read-Object {
    $script:Pos++
    $obj = New-Object System.Collections.Hashtable -ArgumentList ([System.StringComparer]::Ordinal)
    Skip-Ws
    if ((Peek-Code) -eq 125) {
        $script:Pos++
        return ,$obj
    }
    while ($true) {
        Skip-Ws
        if ((Peek-Code) -ne 34) { Fail-Run 'expected object key' }
        $rawKey = Read-String
        foreach ($ch in $rawKey.ToCharArray()) {
            if ([int]$ch -gt 127) { Fail-Run 'non-ASCII key' }
        }
        Skip-Ws
        if ((Peek-Code) -ne 58) { Fail-Run 'expected colon' }
        $script:Pos++
        $val = Read-Value
        if ($obj.ContainsKey($rawKey)) { Fail-Run 'duplicate key' }
        $obj[$rawKey] = $val
        Skip-Ws
        $code = Peek-Code
        if ($code -eq 44) {
            $script:Pos++
        } elseif ($code -eq 125) {
            $script:Pos++
            return ,$obj
        } else {
            Fail-Run 'expected , or }'
        }
    }
}

function Read-Array {
    $script:Pos++
    $list = New-Object System.Collections.ArrayList
    Skip-Ws
    if ((Peek-Code) -eq 93) {
        $script:Pos++
        return ,$list
    }
    while ($true) {
        $val = Read-Value
        [void]$list.Add($val)
        Skip-Ws
        $code = Peek-Code
        if ($code -eq 44) {
            $script:Pos++
        } elseif ($code -eq 93) {
            $script:Pos++
            return ,$list
        } else {
            Fail-Run 'expected , or ]'
        }
    }
}

function Read-Value {
    Skip-Ws
    $code = Peek-Code
    if ($code -lt 0) { Fail-Run 'unexpected end of value' }
    if ($code -eq 123) { $v = Read-Object; return ,$v }
    if ($code -eq 91) { $v = Read-Array; return ,$v }
    if ($code -eq 34) { return (Read-String) }
    if ($code -eq 116) { Read-Literal 'true'; return $true }
    if ($code -eq 102) { Read-Literal 'false'; return $false }
    if ($code -eq 110) { Read-Literal 'null'; return $null }
    if ($code -eq 45 -or ($code -ge 48 -and $code -le 57)) { return (Read-Number) }
    Fail-Run 'unexpected character'
}

function Assert-Scalar([string]$Name) {
    $len = $Name.Length
    $i = 0
    while ($i -lt $len) {
        $c = $Name[$i]
        if ([char]::IsHighSurrogate($c)) {
            if (($i + 1) -lt $len -and [char]::IsLowSurrogate($Name[$i + 1])) {
                $i += 2
                continue
            }
            Fail-Run 'lone surrogate in name'
        }
        if ([char]::IsLowSurrogate($c)) { Fail-Run 'lone surrogate in name' }
        $i++
    }
}

function Get-ActiveNames([string]$Feed) {
    if ($Feed.Length -eq 0) { Fail-Run 'feed is empty' }
    $parts = $Feed.Split([char]10)
    $count = $parts.Length
    if ($parts[$count - 1].Length -eq 0) { $count-- }
    if ($count -eq 0) { Fail-Run 'feed is empty' }

    $resultSeen = $false
    $rows = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $count; $i++) {
        $line = $parts[$i]
        $script:Text = $line
        $script:Pos = 0
        $script:Len = $line.Length
        $rec = Read-Value
        Skip-Ws
        if ($script:Pos -ne $script:Len) { Fail-Run 'trailing data on line' }
        if (-not ($rec -is [hashtable])) { Fail-Run 'record is not an object' }
        if (-not $rec.ContainsKey('kind')) { Fail-Run 'record without kind' }
        $kind = $rec['kind']
        if (-not ($kind -is [string])) { Fail-Run 'kind is not a string' }
        if ($kind -ceq 'log' -or $kind -ceq 'progress') { continue }
        if ($resultSeen) { Fail-Run 'data after final result' }
        if ($kind -ceq 'data') {
            if (-not $rec.ContainsKey('data')) { Fail-Run 'missing data payload' }
            $data = $rec['data']
            if (-not ($data -is [hashtable])) { Fail-Run 'data payload is not an object' }
            if (-not $data.ContainsKey('rows')) { Fail-Run 'missing rows' }
            $dataRows = $data['rows']
            if (-not ($dataRows -is [System.Collections.ArrayList])) { Fail-Run 'rows is not an array' }
            foreach ($r in $dataRows) { [void]$rows.Add($r) }
        } elseif ($kind -ceq 'result') {
            $resultSeen = $true
            if (-not $rec.ContainsKey('result')) { Fail-Run 'missing result payload' }
            if (-not ($rec['result'] -is [hashtable])) { Fail-Run 'result payload is not an object' }
        } elseif ($kind -ceq 'error') {
            Fail-Run 'error record present'
        } else {
            Fail-Run 'unknown kind'
        }
    }
    if (-not $resultSeen) { Fail-Run 'no final result' }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $active = New-Object 'System.Collections.Generic.List[string]'
    foreach ($row in $rows) {
        if (-not ($row -is [hashtable])) { Fail-Run 'row is not an object' }
        if (-not $row.ContainsKey('active')) { Fail-Run 'row without active' }
        if (-not ($row['active'] -is [bool])) { Fail-Run 'active is not boolean' }
        if (-not $row.ContainsKey('name')) { Fail-Run 'row without name' }
        $nm = $row['name']
        if (-not ($nm -is [string])) { Fail-Run 'name is not a string' }
        if ($nm.Length -eq 0) { Fail-Run 'empty name' }
        Assert-Scalar $nm
        if ($row['active']) {
            if ($seen.Add($nm)) { $active.Add($nm) }
        }
    }
    return ,$active
}

function Get-SortKey([string]$Name) {
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $Name.ToCharArray()) {
        $c = [int]$ch
        if ($c -ge 0xD800 -and $c -le 0xDFFF) {
            $c += 0x2000
        } elseif ($c -ge 0xE000) {
            $c -= 0x800
        }
        [void]$sb.Append([char]$c)
    }
    return $sb.ToString()
}

function Build-Json($Names) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('[')
    for ($i = 0; $i -lt $Names.Length; $i++) {
        if ($i -gt 0) { [void]$sb.Append(',') }
        [void]$sb.Append('"')
        foreach ($ch in $Names[$i].ToCharArray()) {
            $c = [int]$ch
            switch ($c) {
                34 { [void]$sb.Append('\"') }
                92 { [void]$sb.Append('\\') }
                8 { [void]$sb.Append('\b') }
                12 { [void]$sb.Append('\f') }
                10 { [void]$sb.Append('\n') }
                13 { [void]$sb.Append('\r') }
                9 { [void]$sb.Append('\t') }
                default {
                    if ($c -lt 32) {
                        [void]$sb.Append(('\u{0:x4}' -f $c))
                    } else {
                        [void]$sb.Append($ch)
                    }
                }
            }
        }
        [void]$sb.Append('"')
    }
    [void]$sb.Append(']')
    [void]$sb.Append([char]10)
    return $sb.ToString()
}

function Invoke-Main {
    if ($script:CliArgs.Count -ne 1) { Fail-Run 'expected exactly one ROOT argument' }
    $rootArg = [string]$script:CliArgs[0]
    if ($rootArg.Length -eq 0) { Fail-Run 'empty ROOT' }

    $base = (Get-Location).ProviderPath
    $root = [IO.Path]::GetFullPath([IO.Path]::Combine($base, $rootArg))
    if (-not [IO.Directory]::Exists($root)) { Fail-Run 'ROOT is not a directory' }
    if (([IO.File]::GetAttributes($root) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail-Run 'ROOT is a link' }

    $feedPath = [IO.Path]::Combine($root, 'feed.jsonl')
    if (-not [IO.File]::Exists($feedPath)) { Fail-Run 'feed.jsonl missing' }
    if (([IO.File]::GetAttributes($feedPath) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail-Run 'feed.jsonl is a link' }

    $dest = [IO.Path]::Combine($root, 'names.json')
    if ([IO.Directory]::Exists($dest)) { Fail-Run 'names.json is a directory' }
    if ([IO.File]::Exists($dest)) {
        if (([IO.File]::GetAttributes($dest) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail-Run 'names.json is a link' }
    }

    $bytes = [IO.File]::ReadAllBytes($feedPath)
    $strict = New-Object System.Text.UTF8Encoding -ArgumentList @($false, $true)
    $feedText = $strict.GetString($bytes)

    $names = Get-ActiveNames $feedText
    $sorted = $names.Count
    $keys = New-Object 'string[]' $sorted
    $vals = New-Object 'string[]' $sorted
    for ($i = 0; $i -lt $sorted; $i++) {
        $vals[$i] = $names[$i]
        $keys[$i] = Get-SortKey $names[$i]
    }
    [Array]::Sort($keys, $vals, [StringComparer]::Ordinal)

    $json = Build-Json $vals
    $outBytes = (New-Object System.Text.UTF8Encoding -ArgumentList @($false)).GetBytes($json)

    $tmp = [IO.Path]::Combine($root, '.names.json.' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllBytes($tmp, $outBytes)
        if ([IO.File]::Exists($dest)) {
            [IO.File]::Replace($tmp, $dest, [NullString]::Value)
        } else {
            [IO.File]::Move($tmp, $dest)
        }
    } finally {
        if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) }
    }
}

try {
    Invoke-Main
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
