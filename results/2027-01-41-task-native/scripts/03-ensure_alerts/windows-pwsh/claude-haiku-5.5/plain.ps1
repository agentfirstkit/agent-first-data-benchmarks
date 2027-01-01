# solution.ps1 - set delivery.alerts.enabled = true in ROOT\monitor.toml
# Usage: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1 ROOT
# Exit 0 on success (file changed or already true); nonzero on invalid input (no file changed).

$ErrorActionPreference = 'Stop'

class TNode {
    [string]$Kind      # table | aot | array | value
    [string]$Origin    # table: root | header | implicit | dotted | inline
    [string]$VType     # value: string | bool | int | float | datetime
    [object]$Val
    [int]$Start
    [int]$End
    [System.Collections.Generic.Dictionary[string,object]]$Map
    [System.Collections.Generic.List[object]]$Items

    TNode([string]$kind) {
        $this.Kind = $kind
        $this.Origin = ''
        $this.VType = ''
        $this.Start = 0
        $this.End = 0
        $this.Map = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
        $this.Items = [System.Collections.Generic.List[object]]::new()
    }
}

$script:S = ''
$script:N = 0
$script:P = 0

function Fail([string]$msg) {
    throw ('invalid: ' + $msg)
}

function Peek([int]$k = 0) {
    $i = $script:P + $k
    if ($i -lt 0 -or $i -ge $script:N) { return $null }
    return $script:S[$i]
}

function CheckCtrl($c) {
    $code = [int][char]$c
    if ((($code -lt 0x20) -and ($code -ne 9)) -or ($code -eq 0x7F)) { Fail 'control character' }
}

function SkipWs {
    while ($script:P -lt $script:N) {
        $c = $script:S[$script:P]
        if ($c -ceq ' ' -or $c -ceq "`t") { $script:P++ } else { break }
    }
}

function SkipComment {
    # positioned at '#'; stops before LF or CRLF
    while ($script:P -lt $script:N) {
        $c = $script:S[$script:P]
        if ($c -ceq "`n") { return }
        if ($c -ceq "`r") {
            if ((Peek 1) -ceq "`n") { return }
            Fail 'bare CR in comment'
        }
        CheckCtrl $c
        $script:P++
    }
}

function SkipWsNl {
    while ($true) {
        $c = Peek
        if ($c -ceq ' ' -or $c -ceq "`t" -or $c -ceq "`n") { $script:P++ }
        elseif ($c -ceq "`r" -and (Peek 1) -ceq "`n") { $script:P += 2 }
        elseif ($c -ceq '#') { SkipComment }
        else { return }
    }
}

function ExpectLineEnd {
    SkipWs
    if ($script:P -ge $script:N) { return }
    if ((Peek) -ceq '#') { SkipComment }
    if ($script:P -ge $script:N) { return }
    $c = $script:S[$script:P]
    if ($c -ceq "`n") { $script:P++; return }
    if ($c -ceq "`r" -and (Peek 1) -ceq "`n") { $script:P += 2; return }
    Fail 'expected end of line'
}

function ReadUnicode([int]$n) {
    if ($script:P + $n -gt $script:N) { Fail 'short unicode escape' }
    $hex = $script:S.Substring($script:P, $n)
    if ($hex -cnotmatch '^[0-9A-Fa-f]+$') { Fail 'bad unicode escape' }
    $script:P += $n
    $cp = [Convert]::ToInt64($hex, 16)
    if ($cp -gt 0x10FFFF -or ($cp -ge 0xD800 -and $cp -le 0xDFFF)) { Fail 'bad code point' }
    return [char]::ConvertFromUtf32([int]$cp)
}

function ParseEscape {
    # positioned at backslash
    $script:P++
    $e = Peek
    if ($null -eq $e) { Fail 'bad escape' }
    $script:P++
    if ($e -ceq 'b') { return "`b" }
    if ($e -ceq 't') { return "`t" }
    if ($e -ceq 'n') { return "`n" }
    if ($e -ceq 'f') { return "`f" }
    if ($e -ceq 'r') { return "`r" }
    if ($e -ceq '"') { return '"' }
    if ($e -ceq '\') { return '\' }
    if ($e -ceq 'u') { return (ReadUnicode 4) }
    if ($e -ceq 'U') { return (ReadUnicode 8) }
    Fail 'bad escape'
}

function ParseBasicString {
    $script:P++
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($script:P -ge $script:N) { Fail 'unterminated string' }
        $c = $script:S[$script:P]
        if ($c -ceq '"') { $script:P++; return $sb.ToString() }
        if ($c -ceq '\') { [void]$sb.Append((ParseEscape)); continue }
        if ($c -ceq "`n" -or $c -ceq "`r") { Fail 'newline in string' }
        CheckCtrl $c
        [void]$sb.Append($c)
        $script:P++
    }
}

function ParseLiteralString {
    $script:P++
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($script:P -ge $script:N) { Fail 'unterminated literal string' }
        $c = $script:S[$script:P]
        if ($c -ceq "'") { $script:P++; return $sb.ToString() }
        if ($c -ceq "`n" -or $c -ceq "`r") { Fail 'newline in literal string' }
        CheckCtrl $c
        [void]$sb.Append($c)
        $script:P++
    }
}

function ParseMulti([bool]$basic) {
    # positioned at the first of three quotes
    $script:P += 3
    if ((Peek) -ceq "`n") { $script:P++ }
    elseif ((Peek) -ceq "`r" -and (Peek 1) -ceq "`n") { $script:P += 2 }
    if ($basic) { $q = '"' } else { $q = "'" }
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($script:P -ge $script:N) { Fail 'unterminated multiline string' }
        $c = $script:S[$script:P]
        if ($c -ceq $q) {
            $run = 0
            while ((Peek $run) -ceq $q) { $run++ }
            if ($run -ge 3) {
                if ($run -gt 5) { Fail 'too many quotes' }
                [void]$sb.Append(([string]$q) * ($run - 3))
                $script:P += $run
                return $sb.ToString()
            }
            [void]$sb.Append(([string]$q) * $run)
            $script:P += $run
            continue
        }
        if ($basic -and $c -ceq '\') {
            $j = $script:P + 1
            while ($j -lt $script:N -and ($script:S[$j] -ceq ' ' -or $script:S[$j] -ceq "`t")) { $j++ }
            $isNl = $false
            if ($j -lt $script:N) {
                if ($script:S[$j] -ceq "`n") { $isNl = $true }
                elseif ($script:S[$j] -ceq "`r" -and ($j + 1) -lt $script:N -and $script:S[$j + 1] -ceq "`n") { $isNl = $true }
            }
            if ($isNl) {
                $script:P = $j
                while ($script:P -lt $script:N -and ($script:S[$script:P] -ceq ' ' -or $script:S[$script:P] -ceq "`t" -or $script:S[$script:P] -ceq "`n" -or $script:S[$script:P] -ceq "`r")) { $script:P++ }
                continue
            }
            [void]$sb.Append((ParseEscape))
            continue
        }
        if ($c -ceq "`r") {
            if ((Peek 1) -ceq "`n") { [void]$sb.Append("`r`n"); $script:P += 2; continue }
            Fail 'bare CR in multiline string'
        }
        if ($c -ceq "`n") { [void]$sb.Append($c); $script:P++; continue }
        CheckCtrl $c
        [void]$sb.Append($c)
        $script:P++
    }
}

function ReadToken {
    $st = $script:P
    while ($script:P -lt $script:N -and ($script:S[$script:P] -cmatch '[A-Za-z0-9_+\-.:]')) { $script:P++ }
    $tok = $script:S.Substring($st, $script:P - $st)
    # local date-time with space separator
    if ($tok -cmatch '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' -and (Peek) -ceq ' ' -and (Peek 1) -cmatch '^[0-9]$') {
        $script:P++
        while ($script:P -lt $script:N -and ($script:S[$script:P] -cmatch '[A-Za-z0-9_+\-.:]')) { $script:P++ }
        $tok = $script:S.Substring($st, $script:P - $st)
    }
    return $tok
}

function NewValue([string]$type, $val, [int]$st, [int]$en) {
    $n = [TNode]::new('value')
    $n.VType = $type
    $n.Val = $val
    $n.Start = $st
    $n.End = $en
    return $n
}

function ParseKey {
    $segs = New-Object System.Collections.Generic.List[string]
    while ($true) {
        SkipWs
        $c = Peek
        if ($c -ceq '"') { $k = ParseBasicString }
        elseif ($c -ceq "'") { $k = ParseLiteralString }
        else {
            $st = $script:P
            while ($script:P -lt $script:N -and ($script:S[$script:P] -cmatch '[A-Za-z0-9_\-]')) { $script:P++ }
            if ($script:P -eq $st) { Fail 'bad key' }
            $k = $script:S.Substring($st, $script:P - $st)
        }
        $segs.Add([string]$k)
        SkipWs
        if ((Peek) -ceq '.') { $script:P++; continue }
        break
    }
    return ,$segs
}

function InsertDotted($tbl, $segs, $val) {
    $t = $tbl
    $n = $segs.Count
    for ($i = 0; $i -lt $n - 1; $i++) {
        $k = $segs[$i]
        if (-not $t.Map.ContainsKey($k)) {
            $nt = [TNode]::new('table')
            $nt.Origin = 'dotted'
            $t.Map.Add($k, $nt)
        }
        $child = $t.Map[$k]
        if ($child.Kind -cne 'table') { Fail 'dotted key through non-table' }
        if ($child.Origin -ceq 'implicit') { $child.Origin = 'dotted' }
        if ($child.Origin -cne 'dotted') { Fail 'dotted key through closed table' }
        $t = $child
    }
    $last = $segs[$n - 1]
    if ($t.Map.ContainsKey($last)) { Fail 'duplicate key' }
    $t.Map.Add($last, $val)
}

function DefineTable($top, $segs, [bool]$aot) {
    $t = $top
    $n = $segs.Count
    for ($i = 0; $i -lt $n - 1; $i++) {
        $k = $segs[$i]
        if (-not $t.Map.ContainsKey($k)) {
            $nt = [TNode]::new('table')
            $nt.Origin = 'implicit'
            $t.Map.Add($k, $nt)
        }
        $child = $t.Map[$k]
        if ($child.Kind -ceq 'aot') {
            if ($child.Items.Count -eq 0) { Fail 'empty array of tables' }
            $child = $child.Items[$child.Items.Count - 1]
        }
        if ($child.Kind -cne 'table') { Fail 'table path through non-table' }
        if ($child.Origin -ceq 'inline') { Fail 'table path through inline table' }
        $t = $child
    }
    $last = $segs[$n - 1]
    if ($aot) {
        if (-not $t.Map.ContainsKey($last)) {
            $arr = [TNode]::new('aot')
            $t.Map.Add($last, $arr)
        }
        $arr = $t.Map[$last]
        if ($arr.Kind -cne 'aot') { Fail 'array of tables conflicts' }
        $nt = [TNode]::new('table')
        $nt.Origin = 'header'
        $arr.Items.Add($nt)
        return $nt
    }
    if (-not $t.Map.ContainsKey($last)) {
        $nt = [TNode]::new('table')
        $nt.Origin = 'header'
        $t.Map.Add($last, $nt)
        return $nt
    }
    $ex = $t.Map[$last]
    if ($ex.Kind -cne 'table' -or $ex.Origin -cne 'implicit') { Fail 'duplicate table' }
    $ex.Origin = 'header'
    return $ex
}

function ParseArray {
    $script:P++
    $node = [TNode]::new('array')
    while ($true) {
        SkipWsNl
        if ((Peek) -ceq ']') { $script:P++; return $node }
        $v = ParseValue
        $node.Items.Add($v)
        SkipWsNl
        $c = Peek
        if ($c -ceq ',') { $script:P++; continue }
        if ($c -ceq ']') { $script:P++; return $node }
        Fail 'bad array'
    }
}

function ParseInlineTable {
    $script:P++
    $t = [TNode]::new('table')
    $t.Origin = 'inline'
    SkipWs
    if ((Peek) -ceq '}') { $script:P++; return $t }
    while ($true) {
        SkipWs
        $segs = ParseKey
        SkipWs
        if ((Peek) -cne '=') { Fail 'expected = in inline table' }
        $script:P++
        SkipWs
        $v = ParseValue
        InsertDotted $t $segs $v
        SkipWs
        $c = Peek
        if ($c -ceq ',') { $script:P++; continue }
        if ($c -ceq '}') { $script:P++; return $t }
        Fail 'bad inline table'
    }
}

function ParseValue {
    $c = Peek
    $st = $script:P
    if ($c -ceq '"') {
        if ((Peek 1) -ceq '"' -and (Peek 2) -ceq '"') { $str = ParseMulti $true } else { $str = ParseBasicString }
        return (NewValue 'string' $str $st $script:P)
    }
    if ($c -ceq "'") {
        if ((Peek 1) -ceq "'" -and (Peek 2) -ceq "'") { $str = ParseMulti $false } else { $str = ParseLiteralString }
        return (NewValue 'string' $str $st $script:P)
    }
    if ($c -ceq '[') { return (ParseArray) }
    if ($c -ceq '{') { return (ParseInlineTable) }
    $tok = ReadToken
    $en = $script:P
    if ($tok.Length -eq 0) { Fail 'expected value' }
    if ($tok -ceq 'true') { return (NewValue 'bool' $true $st $en) }
    if ($tok -ceq 'false') { return (NewValue 'bool' $false $st $en) }
    if ($tok -cmatch '^[+-]?(inf|nan)$') { return (NewValue 'float' $tok $st $en) }
    if ($tok -cmatch '^[+-]?(0|[1-9](_?[0-9])*)$') { return (NewValue 'int' $tok $st $en) }
    if ($tok -cmatch '^0x[0-9A-Fa-f](_?[0-9A-Fa-f])*$') { return (NewValue 'int' $tok $st $en) }
    if ($tok -cmatch '^0o[0-7](_?[0-7])*$') { return (NewValue 'int' $tok $st $en) }
    if ($tok -cmatch '^0b[01](_?[01])*$') { return (NewValue 'int' $tok $st $en) }
    if ($tok -cmatch '^[+-]?(0|[1-9](_?[0-9])*)(\.[0-9](_?[0-9])*)?([eE][+-]?[0-9](_?[0-9])*)?$' -and $tok -cmatch '[.eE]') { return (NewValue 'float' $tok $st $en) }
    if ($tok -cmatch '^[0-9]{4}-[0-9]{2}-[0-9]{2}([Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?([Zz]|[+-][0-9]{2}:[0-9]{2})?)?$') { return (NewValue 'datetime' $tok $st $en) }
    if ($tok -cmatch '^[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?$') { return (NewValue 'datetime' $tok $st $en) }
    Fail 'bad value'
}

function ParseDocument {
    $top = [TNode]::new('table')
    $top.Origin = 'root'
    $cur = $top
    while ($true) {
        SkipWs
        if ($script:P -ge $script:N) { break }
        $c = $script:S[$script:P]
        if ($c -ceq "`n") { $script:P++; continue }
        if ($c -ceq "`r") {
            if ((Peek 1) -ceq "`n") { $script:P += 2; continue }
            Fail 'bare CR'
        }
        if ($c -ceq '#') { SkipComment; continue }
        if ($c -ceq '[') {
            $aot = ((Peek 1) -ceq '[')
            if ($aot) { $script:P += 2 } else { $script:P++ }
            $segs = ParseKey
            SkipWs
            if ($aot) {
                if ((Peek) -cne ']') { Fail 'expected ]]' }
                $script:P++
            }
            if ((Peek) -cne ']') { Fail 'expected ]' }
            $script:P++
            ExpectLineEnd
            $cur = DefineTable $top $segs $aot
            continue
        }
        $segs = ParseKey
        SkipWs
        if ((Peek) -cne '=') { Fail 'expected =' }
        $script:P++
        SkipWs
        $v = ParseValue
        InsertDotted $cur $segs $v
        ExpectLineEnd
    }
    return $top
}

function GetMember($t, [string]$k) {
    if ($t.Map.ContainsKey($k)) { return $t.Map[$k] }
    return $null
}

try {
    $argv = @($args)
    if ($argv.Count -ne 1) { Fail 'expected exactly one ROOT argument' }
    $rootArg = [string]$argv[0]
    if ($rootArg.Length -eq 0) { Fail 'empty ROOT' }

    $base = (Get-Location).ProviderPath
    $rootFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($base, $rootArg))
    if (-not [System.IO.Directory]::Exists($rootFull)) { Fail 'ROOT is not a directory' }
    if (([System.IO.File]::GetAttributes($rootFull) -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'ROOT is a link' }

    $file = [System.IO.Path]::Combine($rootFull, 'monitor.toml')
    if (-not [System.IO.File]::Exists($file)) { Fail 'monitor.toml missing' }
    if (([System.IO.File]::GetAttributes($file) -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'monitor.toml is a link' }

    $bytes = [System.IO.File]::ReadAllBytes($file)
    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    $script:S = $enc.GetString($bytes)
    $script:N = $script:S.Length
    $script:P = 0
    if ($script:N -gt 0 -and [int]$script:S[0] -eq 0xFEFF) { $script:P = 1 }

    $top = ParseDocument

    $d = GetMember $top 'delivery'
    if ($null -eq $d -or $d.Kind -cne 'table') { Fail 'missing delivery table' }
    $a = GetMember $d 'alerts'
    if ($null -eq $a -or $a.Kind -cne 'table') { Fail 'missing delivery.alerts table' }
    $e = GetMember $a 'enabled'
    if ($null -eq $e) { Fail 'missing delivery.alerts.enabled' }
    if ($e.Kind -cne 'value' -or $e.VType -cne 'bool') { Fail 'delivery.alerts.enabled is not a boolean' }

    if ($e.Val) { exit 0 }

    if ($script:S.Substring($e.Start, $e.End - $e.Start) -cne 'false') { Fail 'internal span mismatch' }
    $newText = $script:S.Substring(0, $e.Start) + 'true' + $script:S.Substring($e.End)
    $out = $enc.GetBytes($newText)
    [System.IO.File]::WriteAllBytes($file, $out)
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
