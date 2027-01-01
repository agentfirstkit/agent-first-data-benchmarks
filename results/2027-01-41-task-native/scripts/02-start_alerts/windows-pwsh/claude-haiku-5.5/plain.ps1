# solution.ps1 -- set delivery.alerts.enabled from false to true in ROOT\monitor.toml
# Usage: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1 ROOT
# Windows PowerShell 5.1. Only monitor.toml is ever written; no temp files are created.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$script:SEP = [string][char]1
$script:ESEP = [string][char]2
$script:src = ''
$script:len = 0
$script:pos = 0
$script:kinds = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
$script:arrCount = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::Ordinal)
$script:target = ''
$script:tgtStart = -1
$script:tgtEnd = -1
$script:tgtType = ''

function Fail([string]$msg) {
    [Console]::Error.WriteLine('error: ' + $msg)
    exit 1
}

function Bad([string]$why) {
    throw ('invalid TOML at offset {0}: {1}' -f $script:pos, $why)
}

# Ordinal, culture-free character comparison
function Is([string]$c, [string]$lit) {
    return [string]::Equals($c, $lit, [StringComparison]::Ordinal)
}

function Ch([int]$k) {
    $i = $script:pos + $k
    if ($i -ge 0 -and $i -lt $script:len) { return [string]$script:src[$i] }
    return ''
}

function Adv([int]$k) {
    $script:pos = $script:pos + $k
}

function JoinKey([string]$a, [string]$b) {
    return $a + $script:SEP + $b
}

function IsSp([string]$c) {
    return ((Is $c ' ') -or (Is $c "`t"))
}

function IsBare([string]$c) {
    return ($c.Length -eq 1) -and ($c -cmatch '^[A-Za-z0-9_\-]$')
}

function IsTok([string]$c) {
    return ($c.Length -eq 1) -and ($c -cmatch '^[A-Za-z0-9_+\-.:]$')
}

function IsDigit([string]$c) {
    return ($c.Length -eq 1) -and ($c -cmatch '^[0-9]$')
}

function CheckChar([string]$c) {
    if ($c.Length -eq 0) { return }
    $n = [int][char]$c
    if (($n -lt 32 -and $n -ne 9) -or $n -eq 127) { Bad 'control character' }
}

function SkipSpaces {
    while (($script:pos -lt $script:len) -and (IsSp (Ch 0))) { Adv 1 }
}

function SkipComment {
    Adv 1
    while ($script:pos -lt $script:len) {
        $c = Ch 0
        if (Is $c "`n") { return }
        if (Is $c "`r") {
            if (Is (Ch 1) "`n") { return }
            Bad 'bare CR'
        }
        CheckChar $c
        Adv 1
    }
}

function EndOfStatement {
    SkipSpaces
    if (($script:pos -lt $script:len) -and (Is (Ch 0) '#')) { SkipComment }
    if ($script:pos -ge $script:len) { return }
    if (Is (Ch 0) "`n") { return }
    if ((Is (Ch 0) "`r") -and (Is (Ch 1) "`n")) { return }
    Bad 'unexpected characters after value'
}

# Skips spaces, tabs, newlines and comments (inside arrays)
function SkipBlankAndComments {
    while ($script:pos -lt $script:len) {
        $c = Ch 0
        if (IsSp $c) { Adv 1 }
        elseif (Is $c "`n") { Adv 1 }
        elseif (Is $c "`r") {
            if (Is (Ch 1) "`n") { Adv 2 } else { Bad 'bare CR' }
        }
        elseif (Is $c '#') { SkipComment }
        else { return }
    }
}

function AppendRepeat([System.Text.StringBuilder]$sb, [string]$s, [int]$n) {
    for ($i = 0; $i -lt $n; $i++) { [void]$sb.Append($s) }
}

function ReadHexDigits([int]$from, [int]$cnt) {
    $h = ''
    for ($i = $from; $i -lt ($from + $cnt); $i++) {
        $d = Ch $i
        if ($d -notmatch '^[0-9A-Fa-f]$') { Bad 'invalid unicode escape' }
        $h = $h + $d
    }
    return $h
}

# Position is on the backslash
function ReadEscape([System.Text.StringBuilder]$sb) {
    $e = Ch 1
    $simple = $null
    if (Is $e 'b') { $simple = "`b" }
    elseif (Is $e 't') { $simple = "`t" }
    elseif (Is $e 'n') { $simple = "`n" }
    elseif (Is $e 'f') { $simple = [string][char]12 }
    elseif (Is $e 'r') { $simple = "`r" }
    elseif (Is $e '"') { $simple = '"' }
    elseif (Is $e '\') { $simple = '\' }
    if ($null -ne $simple) {
        [void]$sb.Append($simple)
        Adv 2
        return
    }
    $cnt = 0
    if (Is $e 'u') { $cnt = 4 }
    elseif (Is $e 'U') { $cnt = 8 }
    if ($cnt -eq 0) { Bad 'invalid escape sequence' }
    $h = ReadHexDigits 2 $cnt
    $v = [Convert]::ToInt64($h, 16)
    if (($v -gt 0x10FFFF) -or (($v -ge 0xD800) -and ($v -le 0xDFFF))) { Bad 'invalid code point' }
    [void]$sb.Append([char]::ConvertFromUtf32([int]$v))
    Adv (2 + $cnt)
}

function SkipBlankLines {
    while ($script:pos -lt $script:len) {
        $c = Ch 0
        if ((IsSp $c) -or (Is $c "`n")) { Adv 1 }
        elseif ((Is $c "`r") -and (Is (Ch 1) "`n")) { Adv 2 }
        else { return }
    }
}

function SkipFirstNewline {
    if (Is (Ch 0) "`n") { Adv 1 }
    elseif ((Is (Ch 0) "`r") -and (Is (Ch 1) "`n")) { Adv 2 }
}

function ReadBasicString([bool]$multi) {
    if ($multi) { Adv 3; SkipFirstNewline } else { Adv 1 }
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($script:pos -ge $script:len) { Bad 'unterminated string' }
        $c = Ch 0
        if (Is $c '"') {
            if (-not $multi) { Adv 1; return $sb.ToString() }
            $k = 0
            while (Is (Ch $k) '"') { $k++ }
            if ($k -lt 3) { AppendRepeat $sb '"' $k; Adv $k; continue }
            if ($k -gt 5) { Bad 'too many quotes' }
            AppendRepeat $sb '"' ($k - 3)
            Adv $k
            return $sb.ToString()
        }
        if (Is $c "`n") {
            if (-not $multi) { Bad 'newline in basic string' }
            [void]$sb.Append("`n")
            Adv 1
            continue
        }
        if (Is $c "`r") {
            if ($multi -and (Is (Ch 1) "`n")) { [void]$sb.Append("`r`n"); Adv 2; continue }
            Bad 'bare CR'
        }
        if (Is $c '\') {
            if ($multi) {
                $k = 1
                while (IsSp (Ch $k)) { $k++ }
                if ((Is (Ch $k) "`n") -or ((Is (Ch $k) "`r") -and (Is (Ch ($k + 1)) "`n"))) {
                    Adv $k
                    SkipBlankLines
                    continue
                }
            }
            ReadEscape $sb
            continue
        }
        CheckChar $c
        [void]$sb.Append($c)
        Adv 1
    }
}

function ReadLiteralString([bool]$multi) {
    if ($multi) { Adv 3; SkipFirstNewline } else { Adv 1 }
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($script:pos -ge $script:len) { Bad 'unterminated string' }
        $c = Ch 0
        if (Is $c "'") {
            if (-not $multi) { Adv 1; return $sb.ToString() }
            $k = 0
            while (Is (Ch $k) "'") { $k++ }
            if ($k -lt 3) { AppendRepeat $sb "'" $k; Adv $k; continue }
            if ($k -gt 5) { Bad 'too many quotes' }
            AppendRepeat $sb "'" ($k - 3)
            Adv $k
            return $sb.ToString()
        }
        if (Is $c "`n") {
            if (-not $multi) { Bad 'newline in literal string' }
            [void]$sb.Append("`n")
            Adv 1
            continue
        }
        if (Is $c "`r") {
            if ($multi -and (Is (Ch 1) "`n")) { [void]$sb.Append("`r`n"); Adv 2; continue }
            Bad 'bare CR'
        }
        CheckChar $c
        [void]$sb.Append($c)
        Adv 1
    }
}

function ParseSimpleKey {
    $c = Ch 0
    if (Is $c '"') { return (ReadBasicString $false) }
    if (Is $c "'") { return (ReadLiteralString $false) }
    $sb = New-Object System.Text.StringBuilder
    while (($script:pos -lt $script:len) -and (IsBare (Ch 0))) {
        [void]$sb.Append((Ch 0))
        Adv 1
    }
    if ($sb.Length -eq 0) { Bad 'expected key' }
    return $sb.ToString()
}

function ParseDottedKey {
    $list = New-Object System.Collections.Generic.List[string]
    while ($true) {
        SkipSpaces
        $list.Add((ParseSimpleKey))
        SkipSpaces
        if (Is (Ch 0) '.') { Adv 1; continue }
        break
    }
    return $list.ToArray()
}

function ReadToken {
    $sb = New-Object System.Text.StringBuilder
    while (($script:pos -lt $script:len) -and (IsTok (Ch 0))) {
        [void]$sb.Append((Ch 0))
        Adv 1
    }
    return $sb.ToString()
}

function ClassifyToken([string]$tok) {
    if ((Is $tok 'true') -or (Is $tok 'false')) { return 'boolean' }
    if ($tok -cmatch '^[+-]?(inf|nan)$') { return 'float' }
    if (($tok -cmatch '^0x[0-9A-Fa-f](_?[0-9A-Fa-f])*$') -or
        ($tok -cmatch '^0o[0-7](_?[0-7])*$') -or
        ($tok -cmatch '^0b[01](_?[01])*$')) { return 'integer' }
    if ($tok -cmatch '^[+-]?(0|[1-9](_?[0-9])*)$') { return 'integer' }
    if ($tok -cmatch '^[+-]?(0|[1-9](_?[0-9])*)((\.[0-9](_?[0-9])*)([eE][+-]?[0-9](_?[0-9])*)?|[eE][+-]?[0-9](_?[0-9])*)$') { return 'float' }
    if ($tok -cmatch '^[0-9]{4}-[0-9]{2}-[0-9]{2}([Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?([Zz]|[+-][0-9]{2}:[0-9]{2})?)?$') { return 'datetime' }
    if ($tok -cmatch '^[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?$') { return 'datetime' }
    Bad 'invalid value'
}

function ParseArray {
    Adv 1
    while ($true) {
        SkipBlankAndComments
        if (Is (Ch 0) ']') { Adv 1; return }
        [void](ParseValue $null)
        SkipBlankAndComments
        if (Is (Ch 0) ',') { Adv 1; continue }
        if (Is (Ch 0) ']') { Adv 1; return }
        Bad 'expected , or ] in array'
    }
}

function ParseInline($base) {
    Adv 1
    SkipSpaces
    if (Is (Ch 0) '}') { Adv 1; return }
    while ($true) {
        ParseKeyValue $base
        SkipSpaces
        if (Is (Ch 0) ',') { Adv 1; SkipSpaces; continue }
        if (Is (Ch 0) '}') { Adv 1; return }
        Bad 'expected , or } in inline table'
    }
}

function ParseValue($base) {
    if ($script:pos -ge $script:len) { Bad 'expected value' }
    $c = Ch 0
    if (Is $c '"') {
        if ((Is (Ch 1) '"') -and (Is (Ch 2) '"')) { [void](ReadBasicString $true) }
        else { [void](ReadBasicString $false) }
        return 'string'
    }
    if (Is $c "'") {
        if ((Is (Ch 1) "'") -and (Is (Ch 2) "'")) { [void](ReadLiteralString $true) }
        else { [void](ReadLiteralString $false) }
        return 'string'
    }
    if (Is $c '[') { ParseArray; return 'array' }
    if (Is $c '{') { ParseInline $base; return 'inline' }
    $tok = ReadToken
    if ($tok.Length -eq 0) { Bad 'expected value' }
    if (($tok -cmatch '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') -and (Is (Ch 0) ' ') -and (IsDigit (Ch 1))) {
        Adv 1
        $tok = $tok + ' ' + (ReadToken)
    }
    return (ClassifyToken $tok)
}

# Records the key path in the kinds map; returns the canonical leaf key
function DefineKey([string]$base, $segs) {
    $cur = $base
    $last = $segs.Count - 1
    for ($i = 0; $i -lt $last; $i++) {
        $key = JoinKey $cur ($segs[$i])
        if ($script:kinds.ContainsKey($key)) {
            $kd = $script:kinds[$key]
            if (Is $kd 'implicit') { $script:kinds[$key] = 'dotted'; $cur = $key }
            elseif (Is $kd 'dotted') { $cur = $key }
            elseif (Is $kd 'array') { $cur = $key + $script:ESEP + [string]$script:arrCount[$key] }
            else { Bad 'dotted key conflicts with an existing definition' }
        }
        else {
            $script:kinds[$key] = 'dotted'
            $cur = $key
        }
    }
    $leaf = JoinKey $cur ($segs[$last])
    if ($script:kinds.ContainsKey($leaf)) { Bad 'duplicate key' }
    return $leaf
}

function ParseKeyValue($base) {
    $segs = @(ParseDottedKey)
    $leaf = $null
    if ($null -ne $base) { $leaf = DefineKey $base $segs }
    SkipSpaces
    if (-not (Is (Ch 0) '=')) { Bad 'expected =' }
    Adv 1
    SkipSpaces
    $vstart = $script:pos
    $t = ParseValue $leaf
    $vend = $script:pos
    if ($null -ne $leaf) {
        if (Is $t 'inline') { $script:kinds[$leaf] = 'inline' } else { $script:kinds[$leaf] = 'value' }
        if ([string]::Equals($leaf, $script:target, [StringComparison]::Ordinal)) {
            $script:tgtStart = $vstart
            $script:tgtEnd = $vend
            $script:tgtType = $t
        }
    }
}

# Registers a [table] or [[array]] header; returns the canonical base key for following pairs
function ResolveHeader($segs, [bool]$isArr) {
    $cur = ''
    $last = $segs.Count - 1
    for ($i = 0; $i -le $last; $i++) {
        $key = JoinKey $cur ($segs[$i])
        if ($i -lt $last) {
            if ($script:kinds.ContainsKey($key)) {
                $kd = $script:kinds[$key]
                if ((Is $kd 'value') -or (Is $kd 'inline')) { Bad 'table path conflicts with a value' }
                if (Is $kd 'array') { $cur = $key + $script:ESEP + [string]$script:arrCount[$key] }
                else { $cur = $key }
            }
            else {
                $script:kinds[$key] = 'implicit'
                $cur = $key
            }
        }
        else {
            if ($isArr) {
                if (-not $script:kinds.ContainsKey($key)) {
                    $script:kinds[$key] = 'array'
                    $script:arrCount[$key] = 1
                }
                elseif (Is $script:kinds[$key] 'array') {
                    $script:arrCount[$key] = $script:arrCount[$key] + 1
                }
                else { Bad 'array of tables conflicts with an existing definition' }
                $cur = $key + $script:ESEP + [string]$script:arrCount[$key]
            }
            else {
                if (-not $script:kinds.ContainsKey($key)) { $script:kinds[$key] = 'table' }
                elseif (Is $script:kinds[$key] 'implicit') { $script:kinds[$key] = 'table' }
                else { Bad 'duplicate table' }
                $cur = $key
            }
        }
    }
    return $cur
}

function ParseDocument([string]$text) {
    $script:src = $text
    $script:len = $text.Length
    $script:pos = 0
    if (($script:len -gt 0) -and ([int][char]$text[0] -eq 0xFEFF)) { $script:pos = 1 }
    $cur = ''
    while ($script:pos -lt $script:len) {
        $c = Ch 0
        if (IsSp $c) { Adv 1; continue }
        if (Is $c "`n") { Adv 1; continue }
        if (Is $c "`r") {
            if (Is (Ch 1) "`n") { Adv 2; continue }
            Bad 'bare CR'
        }
        if (Is $c '#') { SkipComment; continue }
        if (Is $c '[') {
            $isArr = $false
            if (Is (Ch 1) '[') { Adv 2; $isArr = $true } else { Adv 1 }
            SkipSpaces
            $segs = @(ParseDottedKey)
            SkipSpaces
            if (-not (Is (Ch 0) ']')) { Bad 'expected ]' }
            Adv 1
            if ($isArr) {
                if (-not (Is (Ch 0) ']')) { Bad 'expected ]]' }
                Adv 1
            }
            $cur = ResolveHeader $segs $isArr
            EndOfStatement
            continue
        }
        ParseKeyValue $cur
        EndOfStatement
    }
}

try {
    $argv = @($args)
    if ($argv.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
    $rootArg = [string]$argv[0]
    if ($rootArg.Length -eq 0) { Fail 'ROOT is empty' }

    $baseDir = (Get-Location).ProviderPath
    $rootFull = [IO.Path]::GetFullPath([IO.Path]::Combine($baseDir, $rootArg))
    if (-not (Test-Path -LiteralPath $rootFull -PathType Container)) { Fail 'ROOT is not a directory' }
    $rootItem = Get-Item -LiteralPath $rootFull -Force
    if (([int]$rootItem.Attributes -band [int][IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'ROOT is a link' }

    $tomlPath = [IO.Path]::Combine($rootFull, 'monitor.toml')
    if (-not (Test-Path -LiteralPath $tomlPath -PathType Leaf)) { Fail 'monitor.toml is missing' }
    $fileItem = Get-Item -LiteralPath $tomlPath -Force
    if (([int]$fileItem.Attributes -band [int][IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'monitor.toml is a link' }

    $bytes = [IO.File]::ReadAllBytes($tomlPath)
    $strict = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $strict.GetString($bytes)

    $script:target = JoinKey (JoinKey (JoinKey '' 'delivery') 'alerts') 'enabled'
    ParseDocument $text

    if ($script:tgtStart -lt 0) { Fail 'delivery.alerts.enabled is missing' }
    if (-not (Is $script:tgtType 'boolean')) { Fail 'delivery.alerts.enabled is not a boolean' }
    $valText = $text.Substring($script:tgtStart, $script:tgtEnd - $script:tgtStart)
    if (Is $valText 'true') { Fail 'delivery.alerts.enabled is already true' }
    if (-not (Is $valText 'false')) { Fail 'unexpected boolean text' }

    $off = [Text.Encoding]::UTF8.GetByteCount($text.Substring(0, $script:tgtStart))
    $falseBytes = [Text.Encoding]::ASCII.GetBytes('false')
    $trueBytes = [Text.Encoding]::ASCII.GetBytes('true')
    if (($off + 5) -gt $bytes.Length) { Fail 'byte offset mismatch' }
    for ($i = 0; $i -lt 5; $i++) {
        if ($bytes[$off + $i] -ne $falseBytes[$i]) { Fail 'byte offset mismatch' }
    }

    $out = [byte[]]::new($bytes.Length - 1)
    [Array]::Copy($bytes, 0, $out, 0, $off)
    [Array]::Copy($trueBytes, 0, $out, $off, 4)
    [Array]::Copy($bytes, $off + 5, $out, $off + 4, $bytes.Length - $off - 5)

    [IO.File]::WriteAllBytes($tomlPath, $out)

    $check = [IO.File]::ReadAllBytes($tomlPath)
    if ($check.Length -ne $out.Length) { Fail 'verification failed' }
    for ($i = 0; $i -lt $out.Length; $i++) {
        if ($check[$i] -ne $out[$i]) { Fail 'verification failed' }
    }
    exit 0
}
catch {
    Fail $_.Exception.Message
}
