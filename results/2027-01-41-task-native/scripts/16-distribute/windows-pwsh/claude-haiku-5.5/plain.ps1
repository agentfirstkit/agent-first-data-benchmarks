$ErrorActionPreference = 'Stop'

$script:JText = ''
$script:JPos = 0
$script:JNumRe = New-Object System.Text.RegularExpressions.Regex('\G-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?')

function Fail([string]$Message) {
    [Console]::Error.WriteLine('error: ' + $Message)
    exit 1
}

function Test-RealFile([string]$P) {
    if (-not [IO.File]::Exists($P)) { return $false }
    $a = [int][IO.File]::GetAttributes($P)
    return (($a -band 0x400) -eq 0)
}

function Test-RealDir([string]$P) {
    if (-not [IO.Directory]::Exists($P)) { return $false }
    $a = [int][IO.File]::GetAttributes($P)
    return (($a -band 0x400) -eq 0)
}

function Test-AnyEntry([string]$P) {
    if ([IO.File]::Exists($P)) { return $true }
    if ([IO.Directory]::Exists($P)) { return $true }
    $found = Get-Item -LiteralPath $P -Force -ErrorAction SilentlyContinue
    return ($null -ne $found)
}

function Get-JChar {
    if ($script:JPos -lt $script:JText.Length) { return $script:JText[$script:JPos] }
    return [char]0
}

function Skip-JWs {
    while ($script:JPos -lt $script:JText.Length) {
        $c = $script:JText[$script:JPos]
        if ($c -eq ' ' -or $c -eq "`t" -or $c -eq "`n" -or $c -eq "`r") { $script:JPos++ } else { break }
    }
}

function Read-JLiteral([string]$Lit) {
    $t = $script:JText
    $p = $script:JPos
    if (($p + $Lit.Length) -le $t.Length -and [string]::CompareOrdinal($t, $p, $Lit, 0, $Lit.Length) -eq 0) {
        $script:JPos += $Lit.Length
        return $true
    }
    return $false
}

function Parse-JsonString {
    $t = $script:JText
    $p = $script:JPos + 1
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($p -ge $t.Length) { throw 'unterminated string' }
        $c = $t[$p]
        if ($c -eq '"') { $p++; break }
        if ([int]$c -lt 0x20) { throw 'control character in string' }
        if ($c -eq '\') {
            if (($p + 1) -ge $t.Length) { throw 'bad escape' }
            $e = $t[$p + 1]
            if ($e -eq '"') { [void]$sb.Append('"') }
            elseif ($e -eq '\') { [void]$sb.Append('\') }
            elseif ($e -eq '/') { [void]$sb.Append('/') }
            elseif ($e -eq 'b') { [void]$sb.Append([char]8) }
            elseif ($e -eq 'f') { [void]$sb.Append([char]12) }
            elseif ($e -eq 'n') { [void]$sb.Append([char]10) }
            elseif ($e -eq 'r') { [void]$sb.Append([char]13) }
            elseif ($e -eq 't') { [void]$sb.Append([char]9) }
            elseif ($e -eq 'u') {
                if (($p + 5) -ge $t.Length) { throw 'bad unicode escape' }
                $hex = $t.Substring($p + 2, 4)
                if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { throw 'bad unicode escape' }
                [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                $p += 4
            }
            else { throw 'bad escape' }
            $p += 2
        }
        else {
            [void]$sb.Append($c)
            $p++
        }
    }
    $script:JPos = $p
    return $sb.ToString()
}

function Parse-JsonNumber {
    $m = $script:JNumRe.Match($script:JText, $script:JPos)
    if (-not $m.Success -or $m.Index -ne $script:JPos) { throw 'bad number' }
    $script:JPos += $m.Length
    return [double]::Parse($m.Value, [Globalization.CultureInfo]::InvariantCulture)
}

function Parse-JsonArray {
    $script:JPos++
    $list = [System.Collections.Generic.List[object]]::new()
    Skip-JWs
    if ((Get-JChar) -eq ']') { $script:JPos++; return ,$list }
    while ($true) {
        $v = Parse-JsonValue
        $list.Add($v)
        Skip-JWs
        $c = Get-JChar
        if ($c -eq ',') { $script:JPos++; continue }
        if ($c -eq ']') { $script:JPos++; break }
        throw 'bad array'
    }
    return ,$list
}

function Parse-JsonObject {
    $script:JPos++
    $dict = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    Skip-JWs
    if ((Get-JChar) -eq '}') { $script:JPos++; return ,$dict }
    while ($true) {
        Skip-JWs
        if ((Get-JChar) -ne '"') { throw 'expected object key' }
        $key = Parse-JsonString
        foreach ($kc in $key.ToCharArray()) {
            if ([int]$kc -lt 0x20 -or [int]$kc -gt 0x7E) { throw 'non-ASCII or control character in key' }
        }
        if ($dict.ContainsKey($key)) { throw 'duplicate key' }
        Skip-JWs
        if ((Get-JChar) -ne ':') { throw 'expected colon' }
        $script:JPos++
        $val = Parse-JsonValue
        $dict.Add($key, $val)
        Skip-JWs
        $c = Get-JChar
        if ($c -eq ',') { $script:JPos++; continue }
        if ($c -eq '}') { $script:JPos++; break }
        throw 'bad object'
    }
    return ,$dict
}

function Parse-JsonValue {
    Skip-JWs
    if ($script:JPos -ge $script:JText.Length) { throw 'unexpected end of JSON' }
    $c = $script:JText[$script:JPos]
    if ($c -eq '{') { return (Parse-JsonObject) }
    if ($c -eq '[') { return (Parse-JsonArray) }
    if ($c -eq '"') { return (Parse-JsonString) }
    if ($c -eq '-' -or ($c -ge '0' -and $c -le '9')) { return (Parse-JsonNumber) }
    if (Read-JLiteral 'true') { return $true }
    if (Read-JLiteral 'false') { return $false }
    if (Read-JLiteral 'null') { return $null }
    throw 'invalid JSON value'
}

function Read-JsonObject([string]$Path) {
    if (-not (Test-RealFile $Path)) { throw ('missing regular file: ' + $Path) }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $enc.GetString($bytes)
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    $script:JText = $text
    $script:JPos = 0
    $value = Parse-JsonValue
    Skip-JWs
    if ($script:JPos -ne $script:JText.Length) { throw 'trailing data after JSON' }
    if (-not ($value -is [System.Collections.Generic.Dictionary[string, object]])) { throw 'top-level JSON is not an object' }
    return ,$value
}

function Same-Bytes($A, $B) {
    if ($A.Length -ne $B.Length) { return $false }
    for ($i = 0; $i -lt $A.Length; $i++) {
        if ($A[$i] -ne $B[$i]) { return $false }
    }
    return $true
}

try {
    $argv = @($args)
    if ($argv.Count -ne 1) { Fail 'expected exactly one ROOT argument' }
    $rootArg = [string]$argv[0]
    if ($rootArg.Length -eq 0) { Fail 'empty ROOT' }
    $root = [IO.Path]::GetFullPath([IO.Path]::Combine((Get-Location).ProviderPath, $rootArg))
    if (-not (Test-RealDir $root)) { Fail 'ROOT is not a real directory' }

    $release = Read-JsonObject ([IO.Path]::Combine($root, 'release.json'))
    if (-not $release.ContainsKey('publish')) { Fail 'publish missing' }
    $publish = $release['publish']
    if ($publish -isnot [bool]) { Fail 'publish is not a boolean' }
    if (-not $publish) { exit 0 }

    $approval = Read-JsonObject ([IO.Path]::Combine($root, 'approval.json'))
    if (-not $approval.ContainsKey('signed')) { Fail 'signed missing' }
    $signed = $approval['signed']
    if ($signed -isnot [bool]) { Fail 'signed is not a boolean' }
    if (-not $signed) { Fail 'not signed' }

    $bundle = [IO.Path]::Combine($root, 'bundle')
    $shelf = [IO.Path]::Combine($root, 'shelf')
    if (-not (Test-RealDir $bundle)) { Fail 'bundle directory missing' }
    if (-not (Test-RealDir $shelf)) { Fail 'shelf directory missing' }

    $names = @('cover art.bin', 'index.txt')
    $items = [System.Collections.Generic.List[object]]::new()
    foreach ($n in $names) {
        $src = [IO.Path]::Combine($bundle, $n)
        if (-not (Test-RealFile $src)) { Fail ('source missing: ' + $n) }
        $dst = [IO.Path]::Combine($shelf, $n)
        if (Test-AnyEntry $dst) { Fail ('target exists: ' + $n) }
        $data = [IO.File]::ReadAllBytes($src)
        $items.Add(@{ Dst = $dst; Data = $data })
    }

    $created = [System.Collections.Generic.List[string]]::new()
    try {
        foreach ($it in $items) {
            $fs = New-Object IO.FileStream($it['Dst'], [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
            $created.Add($it['Dst'])
            try {
                $fs.Write($it['Data'], 0, $it['Data'].Length)
                $fs.Flush($true)
            }
            finally {
                $fs.Dispose()
            }
        }
        foreach ($it in $items) {
            $back = [IO.File]::ReadAllBytes($it['Dst'])
            if (-not (Same-Bytes $back $it['Data'])) { throw 'byte verification failed' }
        }
    }
    catch {
        foreach ($d in $created) {
            try { [IO.File]::Delete($d) } catch { }
        }
        Fail ('copy failed: ' + $_.Exception.Message)
    }
    exit 0
}
catch {
    Fail ('invalid input: ' + $_.Exception.Message)
}
