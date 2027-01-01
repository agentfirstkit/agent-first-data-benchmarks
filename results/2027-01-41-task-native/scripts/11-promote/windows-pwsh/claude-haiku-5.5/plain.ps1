$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$script:Src = ''
$script:Pos = 0
$script:NumRe = New-Object System.Text.RegularExpressions.Regex('\G-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')

function Peek {
    if ($script:Pos -lt $script:Src.Length) { return $script:Src.Substring($script:Pos, 1) }
    return ''
}

function Skip-Ws {
    while ($script:Pos -lt $script:Src.Length) {
        $ch = $script:Src.Substring($script:Pos, 1)
        if ($ch -ceq ' ' -or $ch -ceq "`t" -or $ch -ceq "`n" -or $ch -ceq "`r") { $script:Pos++ } else { break }
    }
}

function Expect-Char([string]$Want) {
    if ((Peek) -cne $Want) { throw "expected '$Want' at offset $($script:Pos)" }
    $script:Pos++
}

function Read-String {
    $start = $script:Pos
    $script:Pos++
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($script:Pos -ge $script:Src.Length) { throw 'unterminated string' }
        $c = $script:Src.Substring($script:Pos, 1)
        if ($c -ceq '"') { $script:Pos++; break }
        if ([int][char]$c -lt 0x20) { throw 'control character in string' }
        if ($c -ceq '\') {
            if ($script:Pos + 1 -ge $script:Src.Length) { throw 'unterminated escape' }
            $e = $script:Src.Substring($script:Pos + 1, 1)
            $script:Pos += 2
            if ($e -ceq '"') { [void]$sb.Append('"') }
            elseif ($e -ceq '\') { [void]$sb.Append('\') }
            elseif ($e -ceq '/') { [void]$sb.Append('/') }
            elseif ($e -ceq 'b') { [void]$sb.Append([char]8) }
            elseif ($e -ceq 'f') { [void]$sb.Append([char]12) }
            elseif ($e -ceq 'n') { [void]$sb.Append([char]10) }
            elseif ($e -ceq 'r') { [void]$sb.Append([char]13) }
            elseif ($e -ceq 't') { [void]$sb.Append([char]9) }
            elseif ($e -ceq 'u') {
                if ($script:Pos + 4 -gt $script:Src.Length) { throw 'short unicode escape' }
                $hex = $script:Src.Substring($script:Pos, 4)
                if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { throw 'bad unicode escape' }
                [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                $script:Pos += 4
            }
            else { throw 'bad escape sequence' }
        }
        else {
            [void]$sb.Append($c)
            $script:Pos++
        }
    }
    $raw = $script:Src.Substring($start, $script:Pos - $start)
    return @{ Kind = 'string'; Raw = $raw; Value = $sb.ToString() }
}

function Read-Number {
    $m = $script:NumRe.Match($script:Src, $script:Pos)
    if (-not $m.Success) { throw "invalid number at offset $($script:Pos)" }
    $script:Pos += $m.Length
    return @{ Kind = 'number'; Raw = $m.Value }
}

function Read-Literal {
    foreach ($lit in @('true', 'false', 'null')) {
        if (($script:Pos + $lit.Length) -le $script:Src.Length -and $script:Src.Substring($script:Pos, $lit.Length) -ceq $lit) {
            $script:Pos += $lit.Length
            return @{ Kind = $lit; Raw = $lit }
        }
    }
    throw "invalid literal at offset $($script:Pos)"
}

function Read-Value([int]$Depth) {
    if ($Depth -gt 256) { throw 'nesting too deep' }
    Skip-Ws
    $ch = Peek
    if ($ch -ceq '') { throw 'unexpected end of input' }
    if ($ch -ceq '{') { return (Read-Object $Depth) }
    if ($ch -ceq '[') { return (Read-Array $Depth) }
    if ($ch -ceq '"') { return (Read-String) }
    if ($ch -ceq '-' -or $ch -match '^[0-9]$') { return (Read-Number) }
    return (Read-Literal)
}

function Read-Object([int]$Depth) {
    Expect-Char '{'
    $node = @{
        Kind     = 'object'
        KeyNames = New-Object 'System.Collections.Generic.List[string]'
        KeyRaws  = New-Object 'System.Collections.Generic.List[string]'
        Members  = New-Object 'System.Collections.Generic.List[object]'
    }
    Skip-Ws
    if ((Peek) -ceq '}') { $script:Pos++; return $node }
    while ($true) {
        Skip-Ws
        if ((Peek) -cne '"') { throw "expected object key at offset $($script:Pos)" }
        $keyNode = Read-String
        $name = [string]$keyNode.Value
        foreach ($kc in $name.ToCharArray()) {
            if ([int]$kc -gt 127) { throw 'non-ASCII key name' }
        }
        if ($node.KeyNames.Contains($name)) { throw "duplicate key '$name'" }
        Skip-Ws
        Expect-Char ':'
        $val = Read-Value ($Depth + 1)
        $node.KeyNames.Add($name)
        $node.KeyRaws.Add([string]$keyNode.Raw)
        $node.Members.Add($val)
        Skip-Ws
        $ch = Peek
        if ($ch -ceq ',') { $script:Pos++; continue }
        if ($ch -ceq '}') { $script:Pos++; return $node }
        throw "expected ',' or '}' at offset $($script:Pos)"
    }
}

function Read-Array([int]$Depth) {
    Expect-Char '['
    $node = @{
        Kind  = 'array'
        Items = New-Object 'System.Collections.Generic.List[object]'
    }
    Skip-Ws
    if ((Peek) -ceq ']') { $script:Pos++; return $node }
    while ($true) {
        $val = Read-Value ($Depth + 1)
        $node.Items.Add($val)
        Skip-Ws
        $ch = Peek
        if ($ch -ceq ',') { $script:Pos++; continue }
        if ($ch -ceq ']') { $script:Pos++; return $node }
        throw "expected ',' or ']' at offset $($script:Pos)"
    }
}

function Write-Node($Node, [System.Text.StringBuilder]$Sb) {
    $kind = [string]$Node.Kind
    if ($kind -ceq 'object') {
        [void]$Sb.Append('{')
        $n = $Node.KeyNames.Count
        for ($i = 0; $i -lt $n; $i++) {
            if ($i -gt 0) { [void]$Sb.Append(',') }
            [void]$Sb.Append([string]$Node.KeyRaws[$i])
            [void]$Sb.Append(':')
            Write-Node ($Node.Members[$i]) $Sb
        }
        [void]$Sb.Append('}')
    }
    elseif ($kind -ceq 'array') {
        [void]$Sb.Append('[')
        $n = $Node.Items.Count
        for ($i = 0; $i -lt $n; $i++) {
            if ($i -gt 0) { [void]$Sb.Append(',') }
            Write-Node ($Node.Items[$i]) $Sb
        }
        [void]$Sb.Append(']')
    }
    else {
        [void]$Sb.Append([string]$Node.Raw)
    }
}

$code = 0
$fs = $null
try {
    $argv = @($args)
    if ($argv.Count -ne 1) { throw 'expected exactly one argument: ROOT' }
    $rootArg = [string]$argv[0]
    if ($rootArg.Length -eq 0) { throw 'ROOT is empty' }

    $rootFull = [IO.Path]::GetFullPath([IO.Path]::Combine([IO.Directory]::GetCurrentDirectory(), $rootArg))
    if (-not [IO.Directory]::Exists($rootFull)) { throw 'ROOT is not a directory' }
    $rootInfo = [IO.DirectoryInfo]::new($rootFull)
    if (($rootInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq [IO.FileAttributes]::ReparsePoint) { throw 'ROOT is a link' }

    $ticketPath = [IO.Path]::Combine($rootFull, 'ticket.json')
    if (-not [IO.File]::Exists($ticketPath)) { throw 'ticket.json is missing or not a regular file' }
    $ticketInfo = [IO.FileInfo]::new($ticketPath)
    if (($ticketInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq [IO.FileAttributes]::ReparsePoint) { throw 'ticket.json is a link' }

    # Exclusive lock for the whole read-modify-write cycle.
    $fs = [IO.FileStream]::new($ticketPath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    $ms = [IO.MemoryStream]::new()
    $fs.CopyTo($ms)
    $orig = $ms.ToArray()

    $bom = $false
    $off = 0
    if ($orig.Length -ge 3 -and $orig[0] -eq 0xEF -and $orig[1] -eq 0xBB -and $orig[2] -eq 0xBF) { $bom = $true; $off = 3 }
    $strictUtf8 = [Text.UTF8Encoding]::new($false, $true)
    $script:Src = $strictUtf8.GetString($orig, $off, $orig.Length - $off)

    $script:Pos = 0
    $doc = Read-Value 0
    Skip-Ws
    if ($script:Pos -ne $script:Src.Length) { throw 'trailing data after JSON value' }
    if ([string]$doc.Kind -cne 'object') { throw 'top-level value must be an object' }

    $names = $doc.KeyNames
    $iA = $names.IndexOf('approved')
    $iS = $names.IndexOf('state')
    $iH = $names.IndexOf('history')
    $iD = $names.IndexOf('draft')
    if ($iA -lt 0 -or [string]$doc.Members[$iA].Kind -cne 'true') { throw 'approved must be boolean true' }
    if ($iS -lt 0 -or [string]$doc.Members[$iS].Kind -cne 'string' -or [string]$doc.Members[$iS].Value -cne 'ready') { throw 'state must be the string "ready"' }
    if ($iH -lt 0 -or [string]$doc.Members[$iH].Kind -cne 'array') { throw 'history must be an array' }

    # Mutations: indexes of state/history are taken before removing draft.
    $doc.Members[$iS] = @{ Kind = 'string'; Raw = '"active"'; Value = 'active' }
    $doc.Members[$iH].Items.Add(@{ Kind = 'string'; Raw = '"active"'; Value = 'active' })
    if ($iD -ge 0) {
        $doc.KeyNames.RemoveAt($iD)
        $doc.KeyRaws.RemoveAt($iD)
        $doc.Members.RemoveAt($iD)
    }

    $sb = [Text.StringBuilder]::new()
    Write-Node $doc $sb
    $u8 = [Text.UTF8Encoding]::new($false)
    $body = $u8.GetBytes($sb.ToString())
    $ms2 = [IO.MemoryStream]::new()
    if ($bom) { $ms2.Write([byte[]](0xEF, 0xBB, 0xBF), 0, 3) }
    $ms2.Write($body, 0, $body.Length)
    $newBytes = $ms2.ToArray()

    try {
        $fs.Position = 0
        $fs.SetLength(0)
        $fs.Write($newBytes, 0, $newBytes.Length)
        $fs.Flush()
    }
    catch {
        try { $fs.Position = 0; $fs.SetLength(0); $fs.Write($orig, 0, $orig.Length); $fs.Flush() } catch { }
        throw
    }
}
catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    $code = 1
}
finally {
    if ($null -ne $fs) { $fs.Dispose() }
}
exit $code
