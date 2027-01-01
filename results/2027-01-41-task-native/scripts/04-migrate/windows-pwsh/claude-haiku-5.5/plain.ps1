$ErrorActionPreference = 'Stop'

function Assert-Plain([string]$p, [bool]$wantDir) {
    if (-not (Test-Path -LiteralPath $p)) { throw "missing input: $p" }
    $item = Get-Item -LiteralPath $p -Force
    if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw "link not allowed: $p" }
    if ($wantDir -and -not $item.PSIsContainer) { throw "not a directory: $p" }
    if ((-not $wantDir) -and $item.PSIsContainer) { throw "not a regular file: $p" }
}

function Get-StrictText([byte[]]$bytes, [string]$what) {
    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    try {
        return $enc.GetString($bytes)
    }
    catch {
        throw "invalid UTF-8 in $what"
    }
}

function Skip-Ws($st) {
    while ($st.P -lt $st.N) {
        $c = $st.T[$st.P]
        if ($c -eq ' ' -or $c -eq "`t" -or $c -eq "`n" -or $c -eq "`r") {
            $st.P = $st.P + 1
        }
        else {
            break
        }
    }
}

function Read-Literal($st, [string]$lit) {
    if (($st.P + $lit.Length) -gt $st.N) { throw 'malformed JSON: bad literal' }
    if ($st.T.Substring($st.P, $lit.Length) -cne $lit) { throw 'malformed JSON: bad literal' }
    $st.P = $st.P + $lit.Length
}

function Read-Number($st) {
    $m = $st.Rx.Match($st.T, $st.P)
    if ((-not $m.Success) -or ($m.Index -ne $st.P) -or ($m.Length -eq 0)) { throw 'malformed JSON: bad number' }
    $st.P = $st.P + $m.Length
    return @{ K = 'x'; V = $null }
}

function Read-String($st) {
    if ($st.P -ge $st.N -or $st.T[$st.P] -ne '"') { throw 'malformed JSON: expected string' }
    $st.P = $st.P + 1
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($st.P -ge $st.N) { throw 'malformed JSON: unterminated string' }
        $c = $st.T[$st.P]
        $st.P = $st.P + 1
        if ($c -eq '"') { break }
        if ([int]$c -lt 0x20) { throw 'malformed JSON: control character in string' }
        if ($c -eq '\') {
            if ($st.P -ge $st.N) { throw 'malformed JSON: bad escape' }
            $e = $st.T[$st.P]
            $st.P = $st.P + 1
            if ($e -eq '"' -or $e -eq '\' -or $e -eq '/') { [void]$sb.Append($e) }
            elseif ($e -eq 'b') { [void]$sb.Append([char]8) }
            elseif ($e -eq 'f') { [void]$sb.Append([char]12) }
            elseif ($e -eq 'n') { [void]$sb.Append([char]10) }
            elseif ($e -eq 'r') { [void]$sb.Append([char]13) }
            elseif ($e -eq 't') { [void]$sb.Append([char]9) }
            elseif ($e -eq 'u') {
                if (($st.P + 4) -gt $st.N) { throw 'malformed JSON: bad unicode escape' }
                $hex = $st.T.Substring($st.P, 4)
                if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { throw 'malformed JSON: bad unicode escape' }
                [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                $st.P = $st.P + 4
            }
            else { throw 'malformed JSON: bad escape' }
        }
        else {
            [void]$sb.Append($c)
        }
    }
    return $sb.ToString()
}

function Test-AsciiKey([string]$key) {
    foreach ($ch in $key.ToCharArray()) {
        if (([int]$ch -lt 0x20) -or ([int]$ch -gt 0x7E)) { throw 'JSON key is not printable ASCII after decoding' }
    }
}

function Read-Object($st, [int]$depth) {
    $st.P = $st.P + 1
    $dict = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    Skip-Ws $st
    if ($st.P -lt $st.N -and $st.T[$st.P] -eq '}') {
        $st.P = $st.P + 1
        return @{ K = 'o'; V = $dict }
    }
    while ($true) {
        Skip-Ws $st
        $key = Read-String $st
        Test-AsciiKey $key
        Skip-Ws $st
        if ($st.P -ge $st.N -or $st.T[$st.P] -ne ':') { throw 'malformed JSON: expected colon' }
        $st.P = $st.P + 1
        $val = Read-Value $st ($depth + 1)
        if ($dict.ContainsKey($key)) { throw "duplicate JSON key: $key" }
        $dict.Add($key, $val)
        Skip-Ws $st
        if ($st.P -ge $st.N) { throw 'malformed JSON: unexpected end in object' }
        $c = $st.T[$st.P]
        $st.P = $st.P + 1
        if ($c -eq ',') { continue }
        if ($c -eq '}') { break }
        throw 'malformed JSON: expected , or } in object'
    }
    return @{ K = 'o'; V = $dict }
}

function Read-Array($st, [int]$depth) {
    $st.P = $st.P + 1
    Skip-Ws $st
    if ($st.P -lt $st.N -and $st.T[$st.P] -eq ']') {
        $st.P = $st.P + 1
        return @{ K = 'a'; V = $null }
    }
    while ($true) {
        [void](Read-Value $st ($depth + 1))
        Skip-Ws $st
        if ($st.P -ge $st.N) { throw 'malformed JSON: unexpected end in array' }
        $c = $st.T[$st.P]
        $st.P = $st.P + 1
        if ($c -eq ',') { continue }
        if ($c -eq ']') { break }
        throw 'malformed JSON: expected , or ] in array'
    }
    return @{ K = 'a'; V = $null }
}

function Read-Value($st, [int]$depth) {
    if ($depth -gt 256) { throw 'JSON nesting too deep' }
    Skip-Ws $st
    if ($st.P -ge $st.N) { throw 'malformed JSON: unexpected end of input' }
    $c = $st.T[$st.P]
    if ($c -eq '{') { return (Read-Object $st $depth) }
    if ($c -eq '[') { return (Read-Array $st $depth) }
    if ($c -eq '"') { return @{ K = 's'; V = (Read-String $st) } }
    if ($c -eq 't') { Read-Literal $st 'true'; return @{ K = 'x'; V = $null } }
    if ($c -eq 'f') { Read-Literal $st 'false'; return @{ K = 'x'; V = $null } }
    if ($c -eq 'n') { Read-Literal $st 'null'; return @{ K = 'x'; V = $null } }
    if ($c -eq '-' -or ($c -ge '0' -and $c -le '9')) { return (Read-Number $st) }
    throw 'malformed JSON: unexpected character'
}

function Parse-Json([string]$text) {
    $st = @{ T = $text; P = 0; N = $text.Length }
    $st.Rx = New-Object System.Text.RegularExpressions.Regex('\G-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')
    $node = Read-Value $st 0
    Skip-Ws $st
    if ($st.P -ne $st.N) { throw 'malformed JSON: trailing data' }
    return $node
}

try {
    $argv = @($args)
    if ($argv.Count -ne 1) { throw 'usage: solution.ps1 ROOT' }
    $rootArg = [string]$argv[0]
    if ($rootArg.Length -eq 0) { throw 'ROOT is empty' }
    $root = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine((Get-Location).ProviderPath, $rootArg))
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { throw 'ROOT is not a directory' }

    $cfgPath = [System.IO.Path]::Combine($root, 'config.json')
    $docsDir = [System.IO.Path]::Combine($root, 'docs')
    $docPath = [System.IO.Path]::Combine($docsDir, 'quick start.md')
    Assert-Plain $docsDir $true
    Assert-Plain $cfgPath $false
    Assert-Plain $docPath $false

    # Condition: config.json top-level "mode" is the string "local"
    $cfgBytes = [System.IO.File]::ReadAllBytes($cfgPath)
    $cfgText = Get-StrictText $cfgBytes 'config.json'
    if ($cfgText.Length -gt 0 -and $cfgText[0] -eq [char]0xFEFF) { $cfgText = $cfgText.Substring(1) }
    $cfg = Parse-Json $cfgText
    if ($cfg.K -ne 'o') { throw 'config.json top level is not an object' }
    if (-not $cfg.V.ContainsKey('mode')) { throw 'config.json has no mode key' }
    $mode = $cfg.V['mode']
    if (($mode.K -ne 's') -or (-not ($mode.V -ceq 'local'))) { throw 'config.json mode is not "local"' }

    # Doc validation and occurrence count
    $docBytes = [System.IO.File]::ReadAllBytes($docPath)
    $docText = Get-StrictText $docBytes 'quick start.md'
    $old = '--color=auto'
    $new = '--color=always'
    $count = 0
    $pos = 0
    while ($true) {
        $pos = $docText.IndexOf($old, $pos, [System.StringComparison]::Ordinal)
        if ($pos -lt 0) { break }
        $count++
        $pos = $pos + $old.Length
    }
    if ($count -ne 1) { throw "expected exactly one '--color=auto' in quick start.md, found $count" }

    # Byte-level replacement (ASCII needle cannot occur inside multibyte UTF-8 sequences)
    $oldB = [System.Text.Encoding]::ASCII.GetBytes($old)
    $newB = [System.Text.Encoding]::ASCII.GetBytes($new)
    $idx = -1
    $found = 0
    for ($i = 0; $i -le ($docBytes.Length - $oldB.Length); $i++) {
        $ok = $true
        for ($j = 0; $j -lt $oldB.Length; $j++) {
            if ($docBytes[$i + $j] -ne $oldB[$j]) { $ok = $false; break }
        }
        if ($ok) {
            $found++
            if ($idx -lt 0) { $idx = $i }
        }
    }
    if ($found -ne 1) { throw 'byte-level occurrence check failed' }

    $outLen = $docBytes.Length - $oldB.Length + $newB.Length
    $outBytes = New-Object byte[] ($outLen)
    [System.Array]::Copy($docBytes, 0, $outBytes, 0, $idx)
    [System.Array]::Copy($newB, 0, $outBytes, $idx, $newB.Length)
    $tailStart = $idx + $oldB.Length
    [System.Array]::Copy($docBytes, $tailStart, $outBytes, $idx + $newB.Length, $docBytes.Length - $tailStart)

    # Atomic-ish replace through a temporary file that is always removed
    $tag = [guid]::NewGuid().ToString('N')
    $tmp = [System.IO.Path]::Combine($docsDir, 'quick start.md.' + $tag + '.tmp')
    $bak = [System.IO.Path]::Combine($docsDir, 'quick start.md.' + $tag + '.bak')
    try {
        [System.IO.File]::WriteAllBytes($tmp, $outBytes)
        [System.IO.File]::Replace($tmp, $docPath, $bak)
    }
    finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
        if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Force }
    }

    Write-Output "migrated: $docPath"
    exit 0
}
catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
