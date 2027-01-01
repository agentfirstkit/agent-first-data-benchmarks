$ErrorActionPreference = 'Stop'

$script:B = $null
$script:N = 0
$script:P = 0

function Peek-Byte {
    if ($script:P -ge $script:N) { throw 'unexpected end of JSON' }
    return [int]$script:B[$script:P]
}

function Skip-Ws {
    while ($script:P -lt $script:N) {
        $c = [int]$script:B[$script:P]
        if ($c -eq 0x20 -or $c -eq 0x09 -or $c -eq 0x0A -or $c -eq 0x0D) { $script:P++ } else { break }
    }
}

function Get-HexValue([int]$c) {
    if ($c -ge 0x30 -and $c -le 0x39) { return $c - 0x30 }
    if ($c -ge 0x41 -and $c -le 0x46) { return $c - 0x37 }
    if ($c -ge 0x61 -and $c -le 0x66) { return $c - 0x57 }
    return -1
}

function Test-Digit([int]$c) {
    return ($c -ge 0x30 -and $c -le 0x39)
}

function Skip-Digits {
    $n = 0
    while ($script:P -lt $script:N -and (Test-Digit ([int]$script:B[$script:P]))) { $script:P++; $n++ }
    return $n
}

function Read-StringToken {
    $script:P++
    $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $sb = New-Object System.Text.StringBuilder
    $seg = $script:P
    while ($true) {
        if ($script:P -ge $script:N) { throw 'unterminated string' }
        $c = [int]$script:B[$script:P]
        if ($c -eq 0x22) {
            if ($script:P -gt $seg) { [void]$sb.Append($utf8.GetString($script:B, $seg, $script:P - $seg)) }
            $script:P++
            return $sb.ToString()
        }
        elseif ($c -eq 0x5C) {
            if ($script:P -gt $seg) { [void]$sb.Append($utf8.GetString($script:B, $seg, $script:P - $seg)) }
            $script:P++
            if ($script:P -ge $script:N) { throw 'bad escape' }
            $e = [int]$script:B[$script:P]
            $script:P++
            switch ($e) {
                0x22 { [void]$sb.Append('"') }
                0x5C { [void]$sb.Append('\') }
                0x2F { [void]$sb.Append('/') }
                0x62 { [void]$sb.Append([char]8) }
                0x66 { [void]$sb.Append([char]12) }
                0x6E { [void]$sb.Append([char]10) }
                0x72 { [void]$sb.Append([char]13) }
                0x74 { [void]$sb.Append([char]9) }
                0x75 {
                    if ($script:P + 4 -gt $script:N) { throw 'bad unicode escape' }
                    $code = 0
                    for ($i = 0; $i -lt 4; $i++) {
                        $h = Get-HexValue ([int]$script:B[$script:P + $i])
                        if ($h -lt 0) { throw 'bad unicode escape' }
                        $code = $code * 16 + $h
                    }
                    $script:P += 4
                    [void]$sb.Append([char]$code)
                }
                default { throw 'bad escape' }
            }
            $seg = $script:P
        }
        elseif ($c -lt 0x20) { throw 'control character in string' }
        else { $script:P++ }
    }
}

function Read-NumberToken {
    $c = Peek-Byte
    if ($c -eq 0x2D) { $script:P++; $c = Peek-Byte }
    if ($c -eq 0x30) { $script:P++ }
    elseif (Test-Digit $c) { [void](Skip-Digits) }
    else { throw 'bad number' }
    if ($script:P -lt $script:N -and [int]$script:B[$script:P] -eq 0x2E) {
        $script:P++
        if ((Skip-Digits) -eq 0) { throw 'bad number' }
    }
    if ($script:P -lt $script:N -and ([int]$script:B[$script:P] -eq 0x65 -or [int]$script:B[$script:P] -eq 0x45)) {
        $script:P++
        if ($script:P -lt $script:N -and ([int]$script:B[$script:P] -eq 0x2B -or [int]$script:B[$script:P] -eq 0x2D)) { $script:P++ }
        if ((Skip-Digits) -eq 0) { throw 'bad number' }
    }
}

function Expect-Word([string]$w) {
    foreach ($ch in $w.ToCharArray()) {
        if ((Peek-Byte) -ne [int][char]$ch) { throw 'bad literal' }
        $script:P++
    }
}

function Read-Value {
    Skip-Ws
    $start = $script:P
    $c = Peek-Byte
    if ($c -eq 0x7B) { $r = Read-Object }
    elseif ($c -eq 0x5B) { $r = Read-Array }
    elseif ($c -eq 0x22) { $s = Read-StringToken; $r = @{ Type = 'string'; Text = $s } }
    elseif ($c -eq 0x74) { Expect-Word 'true'; $r = @{ Type = 'true' } }
    elseif ($c -eq 0x66) { Expect-Word 'false'; $r = @{ Type = 'false' } }
    elseif ($c -eq 0x6E) { Expect-Word 'null'; $r = @{ Type = 'null' } }
    else { Read-NumberToken; $r = @{ Type = 'number' } }
    $r.Start = $start
    $r.End = $script:P
    return $r
}

function Read-Object {
    $script:P++
    $members = New-Object System.Collections.ArrayList
    $keys = New-Object 'System.Collections.Generic.HashSet[string]'
    Skip-Ws
    if ((Peek-Byte) -eq 0x7D) { $script:P++; return @{ Type = 'object'; Members = $members } }
    while ($true) {
        Skip-Ws
        if ((Peek-Byte) -ne 0x22) { throw 'expected key' }
        $key = Read-StringToken
        foreach ($ch in $key.ToCharArray()) { if ([int]$ch -gt 127) { throw 'non-ASCII key' } }
        if (-not $keys.Add($key)) { throw 'duplicate key' }
        Skip-Ws
        if ((Peek-Byte) -ne 0x3A) { throw 'expected colon' }
        $script:P++
        $v = Read-Value
        [void]$members.Add(@{ Key = $key; Type = $v.Type; Start = $v.Start; End = $v.End })
        Skip-Ws
        $c = Peek-Byte
        $script:P++
        if ($c -eq 0x2C) { continue }
        if ($c -eq 0x7D) { break }
        throw 'expected , or }'
    }
    return @{ Type = 'object'; Members = $members }
}

function Read-Array {
    $script:P++
    Skip-Ws
    if ((Peek-Byte) -eq 0x5D) { $script:P++; return @{ Type = 'array' } }
    while ($true) {
        [void](Read-Value)
        Skip-Ws
        $c = Peek-Byte
        $script:P++
        if ($c -eq 0x2C) { continue }
        if ($c -eq 0x5D) { break }
        throw 'expected , or ]'
    }
    return @{ Type = 'array' }
}

function Read-Document([byte[]]$bytes) {
    $script:B = $bytes
    $script:N = $bytes.Length
    $script:P = 0
    if ($script:N -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $script:P = 3 }
    $doc = Read-Value
    Skip-Ws
    if ($script:P -ne $script:N) { throw 'trailing data' }
    if ($doc.Type -ne 'object') { throw 'top level must be an object' }
    return $doc
}

function Find-Top($doc, [string]$name) {
    foreach ($m in $doc.Members) {
        if ($m.Key -ceq $name) { return $m }
    }
    return $null
}

function Get-BoolField($doc, [string]$name) {
    $m = Find-Top $doc $name
    if ($null -eq $m) { throw "missing field $name" }
    if ($m.Type -eq 'true') { return $true }
    if ($m.Type -eq 'false') { return $false }
    throw "field $name is not boolean"
}

function Get-RegularFile([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing file $path" }
    $it = Get-Item -LiteralPath $path -Force
    if (([int]$it.Attributes -band [int][System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'link not allowed' }
    return $it.FullName
}

try {
    if ($args.Count -ne 1) { throw 'usage: solution.ps1 ROOT' }
    $rootItem = Get-Item -LiteralPath ([string]$args[0]) -Force
    if (-not $rootItem.PSIsContainer) { throw 'ROOT is not a directory' }
    if (([int]$rootItem.Attributes -band [int][System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'ROOT is a link' }
    $root = $rootItem.FullName

    $statePath = Get-RegularFile ([System.IO.Path]::Combine($root, 'state.json'))
    $stateBytes = [System.IO.File]::ReadAllBytes($statePath)
    $state = Read-Document $stateBytes
    if (Get-BoolField $state 'frozen') { exit 0 }

    $approve = 0
    $veto = $false
    foreach ($name in @('a.json', 'b.json', 'c.json')) {
        $votePath = Get-RegularFile ([System.IO.Path]::Combine($root, $name))
        $doc = Read-Document ([System.IO.File]::ReadAllBytes($votePath))
        if (Get-BoolField $doc 'approve') { $approve++ }
        if (Get-BoolField $doc 'veto') { $veto = $true }
    }
    if ($veto) { throw 'vote vetoed' }
    if ($approve -lt 2) { exit 0 }

    $ch = Find-Top $state 'channel'
    if ($null -eq $ch -or $ch.Type -ne 'string') { throw 'channel must be an existing string' }

    $new = [System.Text.Encoding]::ASCII.GetBytes('"stable"')
    $tailLen = $stateBytes.Length - $ch.End
    $out = [byte[]]::new($ch.Start + $new.Length + $tailLen)
    [Array]::Copy($stateBytes, 0, $out, 0, $ch.Start)
    [Array]::Copy($new, 0, $out, $ch.Start, $new.Length)
    [Array]::Copy($stateBytes, $ch.End, $out, $ch.Start + $new.Length, $tailLen)
    [System.IO.File]::WriteAllBytes($statePath, $out)
    exit 0
}
catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
