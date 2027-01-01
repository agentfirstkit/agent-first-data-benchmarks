$ErrorActionPreference = 'Stop'

$script:ArgList = @($args)
$script:Js = ''
$script:Ji = 0
$script:Enc = New-Object System.Text.UTF8Encoding($false, $true)
$script:NumRe = New-Object System.Text.RegularExpressions.Regex('\G-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')

function Stop-Invalid([string]$Message) {
    throw ('INVALID: ' + $Message)
}

function Skip-Ws {
    $n = $script:Js.Length
    while ($script:Ji -lt $n) {
        $c = [int]$script:Js[$script:Ji]
        if ($c -eq 32 -or $c -eq 9 -or $c -eq 10 -or $c -eq 13) { $script:Ji++ } else { break }
    }
}

function Peek-Char {
    if ($script:Ji -ge $script:Js.Length) { Stop-Invalid 'unexpected end of JSON' }
    return [string]$script:Js[$script:Ji]
}

function Read-JsonString {
    $s = $script:Js
    $n = $s.Length
    if ($script:Ji -ge $n -or [string]$s[$script:Ji] -ne '"') { Stop-Invalid 'expected string' }
    $script:Ji++
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($script:Ji -ge $n) { Stop-Invalid 'unterminated string' }
        $ch = $s[$script:Ji]
        $code = [int]$ch
        if ($code -eq 34) { $script:Ji++; break }
        if ($code -lt 32) { Stop-Invalid 'control character in string' }
        if ($code -eq 92) {
            if ($script:Ji + 1 -ge $n) { Stop-Invalid 'bad escape' }
            $e = [string]$s[$script:Ji + 1]
            switch -CaseSensitive ($e) {
                '"' { [void]$sb.Append('"') }
                '\' { [void]$sb.Append('\') }
                '/' { [void]$sb.Append('/') }
                'b' { [void]$sb.Append([char]8) }
                'f' { [void]$sb.Append([char]12) }
                'n' { [void]$sb.Append([char]10) }
                'r' { [void]$sb.Append([char]13) }
                't' { [void]$sb.Append([char]9) }
                'u' {
                    if ($script:Ji + 5 -ge $n) { Stop-Invalid 'bad unicode escape' }
                    $hex = $s.Substring($script:Ji + 2, 4)
                    if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { Stop-Invalid 'bad unicode escape' }
                    [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                    $script:Ji += 4
                }
                default { Stop-Invalid 'bad escape' }
            }
            $script:Ji += 2
        } else {
            [void]$sb.Append($ch)
            $script:Ji++
        }
    }
    return $sb.ToString()
}

function Read-Value {
    Skip-Ws
    $start = $script:Ji
    $c = Peek-Char
    $s = $script:Js
    $n = $s.Length

    if ($c -eq '{') {
        $script:Ji++
        $dict = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)
        Skip-Ws
        if ((Peek-Char) -eq '}') {
            $script:Ji++
        } else {
            while ($true) {
                Skip-Ws
                if ((Peek-Char) -ne '"') { Stop-Invalid 'expected object key' }
                $key = Read-JsonString
                Skip-Ws
                if ((Peek-Char) -ne ':') { Stop-Invalid 'expected colon' }
                $script:Ji++
                $val = Read-Value
                if ($dict.ContainsKey($key)) { Stop-Invalid 'duplicate key' }
                $dict.Add($key, $val)
                Skip-Ws
                $d = Peek-Char
                if ($d -eq ',') { $script:Ji++; continue }
                if ($d -eq '}') { $script:Ji++; break }
                Stop-Invalid 'expected , or } in object'
            }
        }
        return @{ T = 'o'; V = $dict; S = $start; E = $script:Ji }
    }

    if ($c -eq '[') {
        $script:Ji++
        $count = 0
        Skip-Ws
        if ((Peek-Char) -eq ']') {
            $script:Ji++
        } else {
            while ($true) {
                [void](Read-Value)
                $count++
                Skip-Ws
                $d = Peek-Char
                if ($d -eq ',') { $script:Ji++; continue }
                if ($d -eq ']') { $script:Ji++; break }
                Stop-Invalid 'expected , or ] in array'
            }
        }
        return @{ T = 'a'; V = $count; S = $start; E = $script:Ji }
    }

    if ($c -eq '"') {
        $str = Read-JsonString
        return @{ T = 's'; V = $str; S = $start; E = $script:Ji }
    }

    if ($c -eq '-' -or $c -match '^[0-9]$') {
        $m = $script:NumRe.Match($s, $script:Ji)
        if (-not $m.Success) { Stop-Invalid 'bad number' }
        $script:Ji += $m.Length
        return @{ T = 'n'; V = $m.Value; S = $start; E = $script:Ji }
    }

    foreach ($lit in @('true', 'false', 'null')) {
        if ($script:Ji + $lit.Length -le $n -and $s.Substring($script:Ji, $lit.Length) -ceq $lit) {
            $script:Ji += $lit.Length
            return @{ T = 'l'; V = $lit; S = $start; E = $script:Ji }
        }
    }

    Stop-Invalid 'unexpected token'
}

function Parse-Json([string]$Text) {
    $script:Js = $Text
    $script:Ji = 0
    if ($Text.Length -gt 0 -and [int]$Text[0] -eq 0xFEFF) { $script:Ji = 1 }
    $node = Read-Value
    Skip-Ws
    if ($script:Ji -ne $script:Js.Length) { Stop-Invalid 'trailing data after JSON value' }
    return $node
}

function Get-Member-Node($Node, [string]$Name) {
    if ($Node.T -ne 'o') { Stop-Invalid "expected object for $Name" }
    if (-not $Node.V.ContainsKey($Name)) { Stop-Invalid "missing key $Name" }
    return $Node.V[$Name]
}

function Get-PlainItem([string]$Path, [bool]$WantDir) {
    if (-not (Test-Path -LiteralPath $Path)) { Stop-Invalid "missing: $Path" }
    $it = Get-Item -LiteralPath $Path -Force
    if (($it.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Stop-Invalid "link: $Path" }
    if ($WantDir) {
        if (-not $it.PSIsContainer) { Stop-Invalid "not a directory: $Path" }
    } else {
        if ($it.PSIsContainer) { Stop-Invalid "not a file: $Path" }
    }
    return $it
}

function Read-Utf8File([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $text = $script:Enc.GetString($bytes)
    return @{ B = $bytes; T = $text }
}

function Invoke-Main {
    if ($script:ArgList.Count -ne 1) { Stop-Invalid 'expected exactly one argument: ROOT' }
    $rootArg = [string]$script:ArgList[0]
    if ($rootArg.Length -eq 0) { Stop-Invalid 'empty ROOT' }

    $rootItem = Get-PlainItem $rootArg $true
    $root = $rootItem.FullName

    $ctxPath = [System.IO.Path]::Combine($root, 'context.json')
    [void](Get-PlainItem $ctxPath $false)
    $ctxFile = Read-Utf8File $ctxPath
    $ctxRoot = Parse-Json $ctxFile.T

    $profNode = Get-Member-Node $ctxRoot 'profile'
    if ($profNode.T -ne 's') { Stop-Invalid 'profile must be a string' }
    $profile = $profNode.V

    if ($profile -ceq 'hold') { return 0 }

    if ($profile -ceq 'home') {
        $target = 'local'
    } elseif ($profile -ceq 'away') {
        $target = 'edge'
    } else {
        Stop-Invalid 'unknown profile'
    }

    $cliPath = [System.IO.Path]::Combine($root, 'client.json')
    [void](Get-PlainItem $cliPath $false)
    $cliFile = Read-Utf8File $cliPath
    $cliRoot = Parse-Json $cliFile.T

    $net = Get-Member-Node $cliRoot 'network'
    if ($net.T -ne 'o') { Stop-Invalid 'network must be an object' }
    $zone = Get-Member-Node $net 'zone'
    if ($zone.T -ne 's') { Stop-Invalid 'zone must be a string' }

    if ($zone.V -ceq $target) { return 0 }

    $text = $cliFile.T
    $bytes = $cliFile.B
    $bs = $script:Enc.GetByteCount($text.Substring(0, $zone.S))
    $be = $script:Enc.GetByteCount($text.Substring(0, $zone.E))
    $lit = [System.Text.Encoding]::ASCII.GetBytes('"' + $target + '"')
    $out = New-Object byte[] ($bytes.Length - ($be - $bs) + $lit.Length)
    [System.Array]::Copy($bytes, 0, $out, 0, $bs)
    [System.Array]::Copy($lit, 0, $out, $bs, $lit.Length)
    [System.Array]::Copy($bytes, $be, $out, $bs + $lit.Length, $bytes.Length - $be)
    [System.IO.File]::WriteAllBytes($cliPath, $out)
    return 0
}

$exitCode = 1
try {
    $exitCode = Invoke-Main
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    $exitCode = 1
}
exit $exitCode
