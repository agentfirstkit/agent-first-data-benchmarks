$ErrorActionPreference = 'Stop'

# Usage: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1 ROOT
# Exit 0: success (or release.json authorized=false, nothing touched).
# Exit 1: invalid input, nothing written.
# Exit 2: usage error.

function Stop-Invalid([string]$Message) {
    [Console]::Error.WriteLine("error: $Message")
    exit 1
}

$script:B = $null
$script:N = 0
$script:P = 0

function Skip-Ws {
    while ($script:P -lt $script:N) {
        $c = [int]$script:B[$script:P]
        if ($c -eq 0x20 -or $c -eq 0x09 -or $c -eq 0x0A -or $c -eq 0x0D) {
            $script:P = $script:P + 1
        } else {
            break
        }
    }
}

function Expect-Byte([int]$Code) {
    if ($script:P -ge $script:N -or [int]$script:B[$script:P] -ne $Code) {
        throw "parse: unexpected token at offset $($script:P)"
    }
    $script:P = $script:P + 1
}

function Expect-Literal([string]$Lit) {
    foreach ($ch in $Lit.ToCharArray()) {
        Expect-Byte ([int][char]$ch)
    }
}

function Is-Digit([int]$Code) {
    return ($Code -ge 0x30 -and $Code -le 0x39)
}

function Read-JsonString {
    Expect-Byte 0x22
    $sb = New-Object System.Text.StringBuilder
    $raw = New-Object System.Collections.Generic.List[byte]
    while ($true) {
        if ($script:P -ge $script:N) { throw "parse: unterminated string" }
        $c = [int]$script:B[$script:P]
        if ($c -eq 0x22) {
            $script:P = $script:P + 1
            break
        }
        if ($c -lt 0x20) { throw "parse: control character in string" }
        if ($c -eq 0x5C) {
            if ($raw.Count -gt 0) {
                [void]$sb.Append([Text.Encoding]::UTF8.GetString($raw.ToArray()))
                $raw.Clear()
            }
            $script:P = $script:P + 1
            if ($script:P -ge $script:N) { throw "parse: bad escape" }
            $e = [int]$script:B[$script:P]
            $script:P = $script:P + 1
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
                    if ($script:P + 4 -gt $script:N) { throw "parse: bad unicode escape" }
                    $hex = [Text.Encoding]::ASCII.GetString($script:B, $script:P, 4)
                    if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { throw "parse: bad unicode escape" }
                    [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                    $script:P = $script:P + 4
                }
                default { throw "parse: bad escape" }
            }
        } else {
            $raw.Add([byte]$c)
            $script:P = $script:P + 1
        }
    }
    if ($raw.Count -gt 0) {
        [void]$sb.Append([Text.Encoding]::UTF8.GetString($raw.ToArray()))
    }
    return $sb.ToString()
}

function Read-JsonNumber {
    if ([int]$script:B[$script:P] -eq 0x2D) { $script:P = $script:P + 1 }
    if ($script:P -ge $script:N) { throw "parse: bad number" }
    if ([int]$script:B[$script:P] -eq 0x30) {
        $script:P = $script:P + 1
    } elseif (Is-Digit ([int]$script:B[$script:P])) {
        while ($script:P -lt $script:N -and (Is-Digit ([int]$script:B[$script:P]))) { $script:P = $script:P + 1 }
    } else {
        throw "parse: bad number"
    }
    if ($script:P -lt $script:N -and [int]$script:B[$script:P] -eq 0x2E) {
        $script:P = $script:P + 1
        if (-not ($script:P -lt $script:N -and (Is-Digit ([int]$script:B[$script:P])))) { throw "parse: bad fraction" }
        while ($script:P -lt $script:N -and (Is-Digit ([int]$script:B[$script:P]))) { $script:P = $script:P + 1 }
    }
    if ($script:P -lt $script:N -and ([int]$script:B[$script:P] -eq 0x65 -or [int]$script:B[$script:P] -eq 0x45)) {
        $script:P = $script:P + 1
        if ($script:P -lt $script:N -and ([int]$script:B[$script:P] -eq 0x2B -or [int]$script:B[$script:P] -eq 0x2D)) { $script:P = $script:P + 1 }
        if (-not ($script:P -lt $script:N -and (Is-Digit ([int]$script:B[$script:P])))) { throw "parse: bad exponent" }
        while ($script:P -lt $script:N -and (Is-Digit ([int]$script:B[$script:P]))) { $script:P = $script:P + 1 }
    }
}

function Read-JsonValue([int]$Depth) {
    Skip-Ws
    if ($script:P -ge $script:N) { throw "parse: unexpected end" }
    $start = $script:P
    $c = [int]$script:B[$script:P]
    $type = ''
    $val = $null
    if ($c -eq 0x7B) {
        $type = 'object'
        $val = Read-JsonObject ($Depth + 1)
    } elseif ($c -eq 0x5B) {
        $type = 'array'
        Read-JsonArray ($Depth + 1)
    } elseif ($c -eq 0x22) {
        $type = 'string'
        $val = Read-JsonString
    } elseif ($c -eq 0x74) {
        Expect-Literal 'true'
        $type = 'bool'
        $val = $true
    } elseif ($c -eq 0x66) {
        Expect-Literal 'false'
        $type = 'bool'
        $val = $false
    } elseif ($c -eq 0x6E) {
        Expect-Literal 'null'
        $type = 'null'
    } elseif ($c -eq 0x2D -or (Is-Digit $c)) {
        Read-JsonNumber
        $type = 'number'
    } else {
        throw "parse: unexpected token at offset $start"
    }
    return @{ T = $type; S = $start; E = $script:P; V = $val }
}

function Read-JsonObject([int]$Depth) {
    if ($Depth -gt 512) { throw "parse: nesting too deep" }
    Expect-Byte 0x7B
    $members = New-Object System.Collections.ArrayList
    $seen = New-Object System.Collections.Generic.HashSet[string]
    Skip-Ws
    if ($script:P -lt $script:N -and [int]$script:B[$script:P] -eq 0x7D) {
        $script:P = $script:P + 1
        return ,$members
    }
    while ($true) {
        Skip-Ws
        $key = Read-JsonString
        if (-not $seen.Add($key)) { throw "parse: duplicate key" }
        Skip-Ws
        Expect-Byte 0x3A
        $v = Read-JsonValue $Depth
        [void]$members.Add(@{ K = $key; T = $v.T; S = $v.S; E = $v.E; V = $v.V })
        Skip-Ws
        if ($script:P -ge $script:N) { throw "parse: unexpected end in object" }
        $c = [int]$script:B[$script:P]
        $script:P = $script:P + 1
        if ($c -eq 0x2C) { continue }
        if ($c -eq 0x7D) { break }
        throw "parse: expected , or } in object"
    }
    return ,$members
}

function Read-JsonArray([int]$Depth) {
    if ($Depth -gt 512) { throw "parse: nesting too deep" }
    Expect-Byte 0x5B
    Skip-Ws
    if ($script:P -lt $script:N -and [int]$script:B[$script:P] -eq 0x5D) {
        $script:P = $script:P + 1
        return
    }
    while ($true) {
        [void](Read-JsonValue $Depth)
        Skip-Ws
        if ($script:P -ge $script:N) { throw "parse: unexpected end in array" }
        $c = [int]$script:B[$script:P]
        $script:P = $script:P + 1
        if ($c -eq 0x2C) { continue }
        if ($c -eq 0x5D) { break }
        throw "parse: expected , or ] in array"
    }
}

function Read-JsonDocument([string]$Path) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    $strict = New-Object System.Text.UTF8Encoding($false, $true)
    [void]$strict.GetString($bytes)
    $script:B = $bytes
    $script:N = $bytes.Length
    $script:P = 0
    if ($script:N -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $script:P = 3
    }
    $top = Read-JsonValue 0
    Skip-Ws
    if ($script:P -ne $script:N) { throw "parse: trailing data" }
    if ($top.T -ne 'object') { throw "parse: top level is not an object" }
    return @{ Bytes = $bytes; Members = $top.V }
}

function Get-Entry($Members, [string]$Name) {
    foreach ($m in $Members) {
        if ($m.K -ceq $Name) { return $m }
    }
    return $null
}

function Load-Json([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { Stop-Invalid "missing file: $Path" }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { Stop-Invalid "link not allowed: $Path" }
    try {
        return Read-JsonDocument $Path
    } catch {
        Stop-Invalid "invalid JSON in ${Path}: $($_.Exception.Message)"
    }
}

# ---- main ----
if ($args.Count -ne 1) {
    [Console]::Error.WriteLine("usage: solution.ps1 ROOT")
    exit 2
}
$rootArg = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArg)) { Stop-Invalid "empty ROOT" }

try {
    $root = [IO.Path]::GetFullPath([IO.Path]::Combine($PWD.ProviderPath, $rootArg))
} catch {
    Stop-Invalid "bad ROOT path"
}
if (-not (Test-Path -LiteralPath $root -PathType Container)) { Stop-Invalid "ROOT is not a directory" }

$release = Load-Json ([IO.Path]::Combine($root, 'release.json'))
$auth = Get-Entry $release.Members 'authorized'
if ($null -eq $auth -or $auth.T -ne 'bool') { Stop-Invalid "authorized must be a boolean" }
if (-not $auth.V) { exit 0 }

$plans = New-Object System.Collections.ArrayList
foreach ($name in @('app.json', 'worker.json')) {
    $path = [IO.Path]::Combine($root, $name)
    $doc = Load-Json $path
    $mode = Get-Entry $doc.Members 'mode'
    if ($null -eq $mode -or $mode.T -ne 'string') { Stop-Invalid "${name}: mode must be a string" }
    if ($mode.V -ceq 'modern') { continue }
    if ($mode.V -cne 'legacy') { Stop-Invalid "${name}: mode must be legacy or modern" }
    $ready = Get-Entry $doc.Members 'ready'
    if ($null -eq $ready -or $ready.T -ne 'bool' -or $ready.V -ne $true) {
        Stop-Invalid "${name}: ready must be true"
    }
    [void]$plans.Add(@{ Path = $path; Doc = $doc; Mode = $mode })
}

# All inputs validated; now write.
foreach ($p in $plans) {
    $bytes = [byte[]]$p.Doc.Bytes
    $s = [int]$p.Mode.S
    $e = [int]$p.Mode.E
    $repl = [Text.Encoding]::ASCII.GetBytes('"modern"')
    $tail = $bytes.Length - $e
    $out = [byte[]]::new($s + $repl.Length + $tail)
    [Array]::Copy($bytes, 0, $out, 0, $s)
    [Array]::Copy($repl, 0, $out, $s, $repl.Length)
    [Array]::Copy($bytes, $e, $out, $s + $repl.Length, $tail)
    [IO.File]::WriteAllBytes($p.Path, $out)
}

exit 0
