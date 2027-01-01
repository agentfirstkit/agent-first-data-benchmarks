# solution.ps1 - collect project.name from every src/**/pyproject.toml into ROOT/names.json
# Usage: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1 ROOT
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$script:S = ''
$script:P = 0
$script:Root = $null
$script:Cur = $null
$script:DtRe = New-Object -TypeName System.Text.RegularExpressions.Regex -ArgumentList '\G(?:(?<y>[0-9]{4})-(?<mo>[0-9]{2})-(?<d>[0-9]{2})(?:[Tt ](?<h>[0-9]{2}):(?<mi>[0-9]{2}):(?<s>[0-9]{2})(?:\.[0-9]+)?(?:[Zz]|[+-](?<oh>[0-9]{2}):(?<om>[0-9]{2}))?)?|(?<h2>[0-9]{2}):(?<mi2>[0-9]{2}):(?<s2>[0-9]{2})(?:\.[0-9]+)?)'

function Fail([string]$msg) { throw ('ERROR: ' + $msg) }
function TErr([string]$msg) { throw ('TOML: ' + $msg + ' at offset ' + $script:P) }

function IsLink($fsi) {
    return ((([int]$fsi.Attributes) -band ([int][IO.FileAttributes]::ReparsePoint)) -ne 0)
}

function NewTable([string]$st) {
    $d = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    return [pscustomobject]@{ K = 'tbl'; V = $d; St = $st }
}

function NewTV([string]$k, $v) {
    return [pscustomobject]@{ K = $k; V = $v; St = '' }
}

# ---------- TOML scanner helpers ----------
function TPeek {
    if ($script:P -lt $script:S.Length) { return $script:S[$script:P] }
    return $null
}

function TPeekAt([int]$k) {
    $i = $script:P + $k
    if ($i -lt $script:S.Length) { return $script:S[$i] }
    return $null
}

function TIs([int]$k, [string]$ch) {
    $x = TPeekAt $k
    if ($null -eq $x) { return $false }
    return ([string]$x -ceq $ch)
}

function TDelimAt([int]$i) {
    if ($i -ge $script:S.Length) { return $true }
    $x = $script:S[$i]
    return ($x -eq ' ' -or $x -eq "`t" -or $x -eq "`n" -or $x -eq "`r" -or $x -eq ',' -or $x -eq ']' -or $x -eq '}' -or $x -eq '#')
}

function TSkipWs {
    while ($script:P -lt $script:S.Length) {
        $c = $script:S[$script:P]
        if ($c -eq ' ' -or $c -eq "`t") { $script:P++ } else { return }
    }
}

function TSkipComment {
    $script:P++
    while ($script:P -lt $script:S.Length) {
        $c = $script:S[$script:P]
        if ($c -eq "`n") { return }
        if ($c -eq "`r") {
            if (TIs 1 "`n") { return }
            TErr 'bare CR'
        }
        $code = [int]$c
        if (($code -lt 0x20 -and $code -ne 9) -or $code -eq 0x7F) { TErr 'control character in comment' }
        $script:P++
    }
}

function TEndLine {
    TSkipWs
    if (TIs 0 '#') { TSkipComment }
    if (TIs 0 "`n") { $script:P++; return }
    if (TIs 0 "`r") {
        if (TIs 1 "`n") { $script:P += 2; return }
        TErr 'bare CR'
    }
    if ($script:P -ge $script:S.Length) { return }
    TErr 'unexpected content after value'
}

function TSkipArrWs {
    while ($true) {
        $c = TPeek
        if ($c -eq ' ' -or $c -eq "`t" -or $c -eq "`n") { $script:P++; continue }
        if ($c -eq "`r") {
            if (TIs 1 "`n") { $script:P += 2; continue }
            TErr 'bare CR'
        }
        if ($c -eq '#') { TSkipComment; continue }
        return
    }
}

# ---------- strings ----------
function TEsc($sb) {
    $script:P++
    $e = TPeek
    if ($null -eq $e) { TErr 'bad escape' }
    $es = [string]$e
    if ($es -ceq 'u' -or $es -ceq 'U') {
        $n = 4
        if ($es -ceq 'U') { $n = 8 }
        if (($script:P + 1 + $n) -gt $script:S.Length) { TErr 'short unicode escape' }
        $hex = $script:S.Substring($script:P + 1, $n)
        if ($hex -notmatch '^[0-9A-Fa-f]+$') { TErr 'bad unicode escape' }
        $code = [Convert]::ToInt64($hex, 16)
        if ($code -gt 0x10FFFF -or ($code -ge 0xD800 -and $code -le 0xDFFF)) { TErr 'invalid unicode scalar' }
        [void]$sb.Append([char]::ConvertFromUtf32([int]$code))
        $script:P += 1 + $n
        return
    }
    $map = @{ 'b' = 8; 't' = 9; 'n' = 10; 'f' = 12; 'r' = 13; '"' = 34; '\' = 92 }
    if (-not $map.ContainsKey($es)) { TErr 'invalid escape' }
    [void]$sb.Append([char]([int]$map[$es]))
    $script:P++
}

function TReadString([bool]$multi, [bool]$literal) {
    $qc = [char]34
    if ($literal) { $qc = [char]39 }
    if ($multi) { $script:P += 3 } else { $script:P += 1 }
    if ($multi) {
        if (TIs 0 "`n") { $script:P++ }
        elseif ((TIs 0 "`r") -and (TIs 1 "`n")) { $script:P += 2 }
    }
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        $c = TPeek
        if ($null -eq $c) { TErr 'unterminated string' }
        if ($c -eq $qc) {
            if (-not $multi) { $script:P++; break }
            $r = 0
            while ((TPeekAt $r) -eq $qc) { $r++ }
            if ($r -ge 3) {
                if ($r -gt 5) { TErr 'too many quotes' }
                [void]$sb.Append($qc, $r - 3)
                $script:P += $r
                break
            }
            [void]$sb.Append($qc, $r)
            $script:P += $r
            continue
        }
        if ($c -eq "`n") {
            if (-not $multi) { TErr 'newline in string' }
            [void]$sb.Append($c)
            $script:P++
            continue
        }
        if ($c -eq "`r") {
            if ((-not $multi) -or (-not (TIs 1 "`n"))) { TErr 'bare CR in string' }
            [void]$sb.Append("`r`n")
            $script:P += 2
            continue
        }
        $code = [int]$c
        if (($code -lt 0x20 -and $code -ne 9) -or $code -eq 0x7F) { TErr 'control character in string' }
        if ((-not $literal) -and $c -eq '\') {
            if ($multi) {
                $j = $script:P + 1
                while ($j -lt $script:S.Length -and ($script:S[$j] -eq ' ' -or $script:S[$j] -eq "`t")) { $j++ }
                $ch1 = $null
                if ($j -lt $script:S.Length) { $ch1 = $script:S[$j] }
                $ch2 = $null
                if (($j + 1) -lt $script:S.Length) { $ch2 = $script:S[$j + 1] }
                if ($ch1 -eq "`n" -or ($ch1 -eq "`r" -and $ch2 -eq "`n")) {
                    $script:P = $j
                    while ($true) {
                        $d = TPeek
                        if ($d -eq ' ' -or $d -eq "`t" -or $d -eq "`n") { $script:P++; continue }
                        if ($d -eq "`r" -and (TIs 1 "`n")) { $script:P += 2; continue }
                        break
                    }
                    continue
                }
            }
            TEsc $sb
            continue
        }
        [void]$sb.Append($c)
        $script:P++
    }
    return [pscustomobject]@{ K = 'str'; V = $sb.ToString(); St = '' }
}

# ---------- keys ----------
function TParseKey {
    $c = TPeek
    if ($c -eq '"') { return (TReadString $false $false).V }
    if ($c -eq "'") { return (TReadString $false $true).V }
    $start = $script:P
    while ($script:P -lt $script:S.Length -and ($script:S[$script:P] -cmatch '^[A-Za-z0-9_\-]$')) { $script:P++ }
    if ($script:P -eq $start) { TErr 'expected key' }
    return $script:S.Substring($start, $script:P - $start)
}

function TParseKeyPath {
    $keys = New-Object System.Collections.Generic.List[string]
    while ($true) {
        TSkipWs
        $keys.Add((TParseKey))
        TSkipWs
        if (TIs 0 '.') { $script:P++; continue }
        break
    }
    return , ($keys.ToArray())
}

# ---------- scalars ----------
function CheckTime([string]$hh, [string]$mm, [string]$ss) {
    if ([int]$hh -gt 23 -or [int]$mm -gt 59 -or [int]$ss -gt 60) { TErr 'invalid time' }
}

function TParseScalar {
    $m = $script:DtRe.Match($script:S, $script:P)
    if ($m.Success -and $m.Index -eq $script:P) {
        $end = $script:P + $m.Length
        if (-not (TDelimAt $end)) { TErr 'invalid date-time' }
        if ($m.Groups['y'].Success) {
            $yy = [int]$m.Groups['y'].Value
            $mo = [int]$m.Groups['mo'].Value
            $dd = [int]$m.Groups['d'].Value
            $cal = $yy
            if ($yy -eq 0) { $cal = 2000 }
            if ($mo -lt 1 -or $mo -gt 12) { TErr 'invalid month' }
            if ($dd -lt 1 -or $dd -gt [DateTime]::DaysInMonth($cal, $mo)) { TErr 'invalid day' }
        }
        if ($m.Groups['h'].Success) { CheckTime $m.Groups['h'].Value $m.Groups['mi'].Value $m.Groups['s'].Value }
        if ($m.Groups['h2'].Success) { CheckTime $m.Groups['h2'].Value $m.Groups['mi2'].Value $m.Groups['s2'].Value }
        if ($m.Groups['oh'].Success) {
            if ([int]$m.Groups['oh'].Value -gt 23 -or [int]$m.Groups['om'].Value -gt 59) { TErr 'invalid offset' }
        }
        $script:P = $end
        return NewTV 'dt' $m.Value
    }
    $start = $script:P
    while (-not (TDelimAt $script:P)) { $script:P++ }
    $tok = $script:S.Substring($start, $script:P - $start)
    if ($tok.Length -eq 0) { TErr 'expected value' }
    if ($tok -ceq 'true') { return NewTV 'bool' $true }
    if ($tok -ceq 'false') { return NewTV 'bool' $false }
    if ($tok -cmatch '^[+-]?(inf|nan)$') { return NewTV 'float' $tok }
    if ($tok -cmatch '^(0x[0-9A-Fa-f](_?[0-9A-Fa-f])*|0o[0-7](_?[0-7])*|0b[01](_?[01])*)$') { return NewTV 'int' $tok }
    if ($tok -cmatch '^[+-]?(0|[1-9](_?[0-9])*)$') {
        $t2 = $tok -replace '_', ''
        $lv = [long]0
        if (-not ([long]::TryParse($t2, [ref]$lv))) { TErr 'integer out of range' }
        return NewTV 'int' $tok
    }
    if (($tok -cmatch '^[+-]?(0|[1-9](_?[0-9])*)(\.[0-9](_?[0-9])*)?([eE][+-]?[0-9](_?[0-9])*)?$') -and ($tok -cmatch '[.eE]')) {
        return NewTV 'float' $tok
    }
    TErr 'invalid value'
}

# ---------- values ----------
function TParseArray {
    $script:P++
    $lst = New-Object System.Collections.Generic.List[object]
    while ($true) {
        TSkipArrWs
        $c = TPeek
        if ($null -eq $c) { TErr 'unterminated array' }
        if ($c -eq ']') { $script:P++; break }
        $item = TParseValue
        $lst.Add($item)
        TSkipArrWs
        $c = TPeek
        if ($c -eq ',') { $script:P++; continue }
        if ($c -eq ']') { $script:P++; break }
        TErr 'expected , or ] in array'
    }
    return NewTV 'arr' $lst
}

function AddKV($tbl, [string[]]$keys, $val) {
    $t = $tbl
    $n = $keys.Length
    for ($i = 0; $i -lt ($n - 1); $i++) {
        $d = $t.V
        $k = $keys[$i]
        if (-not $d.ContainsKey($k)) { $d.Add($k, (NewTable 'dotted')) }
        $child = $d[$k]
        if ($child.K -ne 'tbl') { TErr 'key conflicts with non-table' }
        if ($child.St -ne 'dotted' -and $child.St -ne 'implicit') { TErr 'cannot extend table with dotted key' }
        $t = $child
    }
    $d = $t.V
    $last = $keys[$n - 1]
    if ($d.ContainsKey($last)) { TErr 'duplicate key' }
    $d.Add($last, $val)
}

function TParseInline {
    $script:P++
    $t = NewTable 'inline'
    TSkipWs
    if (TIs 0 '}') { $script:P++; return $t }
    while ($true) {
        $keys = TParseKeyPath
        TSkipWs
        if (-not (TIs 0 '=')) { TErr 'expected = in inline table' }
        $script:P++
        TSkipWs
        $v = TParseValue
        AddKV $t $keys $v
        TSkipWs
        $c = TPeek
        if ($c -eq ',') { $script:P++; TSkipWs; continue }
        if ($c -eq '}') { $script:P++; return $t }
        TErr 'expected , or } in inline table'
    }
}

function TParseValue {
    $c = TPeek
    if ($null -eq $c) { TErr 'expected value' }
    if ($c -eq '"') {
        $ml = ((TIs 1 '"') -and (TIs 2 '"'))
        return (TReadString $ml $false)
    }
    if ($c -eq "'") {
        $ml = ((TIs 1 "'") -and (TIs 2 "'"))
        return (TReadString $ml $true)
    }
    if ($c -eq '[') { return (TParseArray) }
    if ($c -eq '{') { return (TParseInline) }
    return (TParseScalar)
}

# ---------- tables ----------
function ResolveHeader($keys, [bool]$isAot) {
    $t = $script:Root
    $n = $keys.Length
    for ($i = 0; $i -lt ($n - 1); $i++) {
        $d = $t.V
        $k = $keys[$i]
        if (-not $d.ContainsKey($k)) { $d.Add($k, (NewTable 'implicit')) }
        $child = $d[$k]
        if ($child.K -eq 'tbl') {
            if ($child.St -eq 'inline') { TErr 'cannot extend inline table' }
            $t = $child
        }
        elseif ($child.K -eq 'aot') {
            $t = $child.V[$child.V.Count - 1]
        }
        else { TErr 'invalid table path' }
    }
    $d = $t.V
    $last = $keys[$n - 1]
    if (-not $isAot) {
        if (-not $d.ContainsKey($last)) {
            $nt = NewTable 'header'
            $d.Add($last, $nt)
            return $nt
        }
        $child = $d[$last]
        if ($child.K -eq 'tbl' -and $child.St -eq 'implicit') {
            $child.St = 'header'
            return $child
        }
        TErr 'duplicate table'
    }
    if (-not $d.ContainsKey($last)) {
        $newList = New-Object System.Collections.Generic.List[object]
        $d.Add($last, (NewTV 'aot' $newList))
    }
    $child = $d[$last]
    if ($child.K -ne 'aot') { TErr 'array of tables conflicts with existing key' }
    $nt = NewTable 'header'
    $child.V.Add($nt)
    return $nt
}

function ParseDoc([string]$text) {
    $script:S = $text
    $script:P = 0
    $script:Root = NewTable 'root'
    $script:Cur = $script:Root
    while ($true) {
        TSkipWs
        $c = TPeek
        if ($null -eq $c) { break }
        if ($c -eq '#') { TSkipComment; continue }
        if ($c -eq "`n") { $script:P++; continue }
        if ($c -eq "`r") {
            if (-not (TIs 1 "`n")) { TErr 'bare CR' }
            $script:P += 2
            continue
        }
        if ($c -eq '[') {
            $script:P++
            $isAot = (TIs 0 '[')
            if ($isAot) { $script:P++ }
            $keys = TParseKeyPath
            if (-not (TIs 0 ']')) { TErr 'expected ]' }
            $script:P++
            if ($isAot) {
                if (-not (TIs 0 ']')) { TErr 'expected ]]' }
                $script:P++
            }
            $script:Cur = ResolveHeader $keys $isAot
            TEndLine
        }
        else {
            $keys = TParseKeyPath
            TSkipWs
            if (-not (TIs 0 '=')) { TErr 'expected =' }
            $script:P++
            TSkipWs
            $v = TParseValue
            AddKV $script:Cur $keys $v
            TEndLine
        }
    }
    return $script:Root
}

function GetProjectName($doc) {
    $rd = $doc.V
    if (-not $rd.ContainsKey('project')) { return $null }
    $proj = $rd['project']
    if ($proj.K -ne 'tbl') { return $null }
    if (-not $proj.V.ContainsKey('name')) { return $null }
    $nm = $proj.V['name']
    if ($nm.K -ne 'str') { return $null }
    return $nm.V
}

function JsonStr([string]$s) {
    $o = New-Object System.Text.StringBuilder
    [void]$o.Append('"')
    foreach ($ch in $s.ToCharArray()) {
        $code = [int]$ch
        if ($ch -eq '"') { [void]$o.Append('\"') }
        elseif ($ch -eq '\') { [void]$o.Append('\\') }
        elseif ($code -lt 0x20) { [void]$o.Append(('\u{0:x4}' -f $code)) }
        else { [void]$o.Append($ch) }
    }
    [void]$o.Append('"')
    return $o.ToString()
}

# ---------- main ----------
$exitCode = 0
$tmp = $null
$bak = $null
try {
    $argv = @($args)
    if ($argv.Count -ne 1) { Fail 'expected exactly one ROOT argument' }
    $rootArg = [string]$argv[0]
    if ($rootArg.Length -eq 0) { Fail 'ROOT is empty' }

    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if ($rootItem -isnot [IO.DirectoryInfo]) { Fail 'ROOT is not a directory' }
    if (IsLink $rootItem) { Fail 'ROOT is a link' }
    $rootFull = $rootItem.FullName

    $srcPath = [IO.Path]::Combine($rootFull, 'src')
    if (-not (Test-Path -LiteralPath $srcPath)) { Fail 'missing src' }
    $srcItem = Get-Item -LiteralPath $srcPath -Force
    if ($srcItem -isnot [IO.DirectoryInfo]) { Fail 'src is not a directory' }
    if (IsLink $srcItem) { Fail 'src is a link' }

    # Walk src recursively (hidden included); reject any link.
    $found = New-Object System.Collections.Generic.List[string]
    $stack = New-Object System.Collections.Generic.Stack[object]
    $stack.Push($srcItem)
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        $children = @($dir.GetFileSystemInfos())
        foreach ($ch in $children) {
            if (IsLink $ch) { Fail ('link found: ' + $ch.FullName) }
            if ($ch -is [IO.DirectoryInfo]) { $stack.Push($ch) }
            elseif ($ch -is [IO.FileInfo]) {
                if ($ch.Name -ceq 'pyproject.toml') { $found.Add($ch.FullName) }
            }
            else { Fail ('unsupported entry: ' + $ch.FullName) }
        }
    }

    # Validate every file before writing anything.
    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    $names = New-Object System.Collections.Generic.List[string]
    foreach ($path in $found) {
        $bytes = [IO.File]::ReadAllBytes($path)
        $text = $null
        try { $text = $utf8Strict.GetString($bytes) }
        catch { Fail ('invalid UTF-8: ' + $path) }
        try { $doc = ParseDoc $text }
        catch { Fail ($path + ': ' + $_.Exception.Message) }
        $nm = GetProjectName $doc
        if ($null -eq $nm -or $nm.Length -eq 0) { Fail ('missing or empty project.name: ' + $path) }
        $names.Add($nm)
    }

    $names.Sort([System.StringComparer]::Ordinal)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('[')
    for ($i = 0; $i -lt $names.Count; $i++) {
        if ($i -gt 0) { [void]$sb.Append(',') }
        [void]$sb.Append((JsonStr $names[$i]))
    }
    [void]$sb.Append(']')
    $outBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($sb.ToString())

    $dest = [IO.Path]::Combine($rootFull, 'names.json')
    $destExists = Test-Path -LiteralPath $dest
    if ($destExists) {
        $destItem = Get-Item -LiteralPath $dest -Force
        if (($destItem -isnot [IO.FileInfo]) -or (IsLink $destItem)) { Fail 'names.json is not a regular file' }
    }

    $tag = [guid]::NewGuid().ToString('N')
    $tmp = [IO.Path]::Combine($rootFull, ('.names.json.' + $tag + '.tmp'))
    $bak = [IO.Path]::Combine($rootFull, ('.names.json.' + $tag + '.bak'))
    [IO.File]::WriteAllBytes($tmp, $outBytes)
    if ($destExists) {
        [IO.File]::Replace($tmp, $dest, $bak)
    }
    else {
        [IO.File]::Move($tmp, $dest)
    }
    $tmp = $null
    if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Force }
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    $exitCode = 1
}
finally {
    foreach ($leftover in @($tmp, $bak)) {
        if ($null -ne $leftover) {
            try {
                if (Test-Path -LiteralPath $leftover) { Remove-Item -LiteralPath $leftover -Force }
            }
            catch { }
        }
    }
}
exit $exitCode
