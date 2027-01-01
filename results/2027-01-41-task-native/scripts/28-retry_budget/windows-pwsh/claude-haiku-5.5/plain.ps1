$ErrorActionPreference = 'Stop'

$script:txt = ''
$script:pos = 0

function Fail([string]$msg) {
    throw ("invalid input: " + $msg)
}

function Peek {
    if ($script:pos -lt $script:txt.Length) { return $script:txt.Substring($script:pos, 1) }
    return ''
}

function SkipWs {
    while ($script:pos -lt $script:txt.Length) {
        $c = $script:txt.Substring($script:pos, 1)
        if ($c -eq ' ' -or $c -eq "`t" -or $c -eq "`r" -or $c -eq "`n") { $script:pos++ }
        else { break }
    }
}

function Expect([string]$ch) {
    if ((Peek) -ne $ch) { Fail ("expected " + $ch) }
    $script:pos++
}

function ParseKey {
    Expect '"'
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        $c = Peek
        if ($c -eq '') { Fail 'unterminated key' }
        if ($c -eq '"') { $script:pos++; break }
        if ($c -eq '\') {
            if ($script:pos + 6 -gt $script:txt.Length) { Fail 'bad escape' }
            if ($script:txt.Substring($script:pos + 1, 1) -cne 'u') { Fail 'bad escape' }
            $hex = $script:txt.Substring($script:pos + 2, 4)
            if ($hex -cnotmatch '^[0-9A-Fa-f]{4}$') { Fail 'bad unicode escape' }
            [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
            $script:pos += 6
        }
        elseif ($c -cmatch '^[A-Za-z0-9_]$') {
            [void]$sb.Append($c)
            $script:pos++
        }
        else { Fail 'bad key character' }
    }
    $name = $sb.ToString()
    if ($name -cnotmatch '^[A-Za-z_][A-Za-z0-9_]*$') { Fail 'bad key name' }
    return $name
}

function ParseValue {
    $start = $script:pos
    $c = Peek
    if ($c -eq '"') {
        $script:pos++
        while ($true) {
            $d = Peek
            if ($d -eq '') { Fail 'unterminated string' }
            if ($d -eq '"') { $script:pos++; break }
            if ($d -cmatch '^[A-Za-z0-9]$') { $script:pos++ }
            else { Fail 'bad string value' }
        }
        return @{ 'Kind' = 'str'; 'Start' = $start; 'End' = $script:pos; 'Text' = ''; 'IsInt' = $false }
    }
    foreach ($w in @('true', 'false', 'null')) {
        if ($script:pos + $w.Length -le $script:txt.Length -and $script:txt.Substring($script:pos, $w.Length) -ceq $w) {
            $script:pos += $w.Length
            $kind = 'bool'
            if ($w -eq 'null') { $kind = 'null' }
            return @{ 'Kind' = $kind; 'Start' = $start; 'End' = $script:pos; 'Text' = $w; 'IsInt' = $false }
        }
    }
    $m = [regex]::Match($script:txt.Substring($script:pos), '^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?')
    if (-not $m.Success -or $m.Length -eq 0) { Fail 'bad value' }
    $script:pos += $m.Length
    $isInt = (-not $m.Groups[2].Success) -and (-not $m.Groups[3].Success)
    return @{ 'Kind' = 'num'; 'Start' = $start; 'End' = $script:pos; 'Text' = $m.Value; 'IsInt' = $isInt }
}

function ParseObject {
    $members = New-Object System.Collections.Hashtable ([StringComparer]::Ordinal)
    SkipWs
    Expect '{'
    SkipWs
    if ((Peek) -eq '}') {
        $script:pos++
    }
    else {
        while ($true) {
            SkipWs
            $name = ParseKey
            if ($members.ContainsKey($name)) { Fail 'duplicate key' }
            SkipWs
            Expect ':'
            SkipWs
            $val = ParseValue
            $members[$name] = $val
            SkipWs
            $d = Peek
            if ($d -eq ',') { $script:pos++; continue }
            if ($d -eq '}') { $script:pos++; break }
            Fail 'expected , or }'
        }
    }
    SkipWs
    if ($script:pos -ne $script:txt.Length) { Fail 'trailing data' }
    return $members
}

try {
    if ($args.Count -lt 1) { Fail 'missing ROOT' }
    $root = [string]$args[0]
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { Fail 'ROOT is not a directory' }
    $rootFull = (Resolve-Path -LiteralPath $root).ProviderPath
    $file = [IO.Path]::Combine($rootFull, 'worker.json')
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { Fail 'worker.json missing' }

    $latin = [Text.Encoding]::GetEncoding(28591)
    $bytes = [IO.File]::ReadAllBytes($file)
    $script:txt = $latin.GetString($bytes)
    $script:pos = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $script:pos = 3
    }

    $members = ParseObject

    if (-not $members.ContainsKey('active')) { Fail 'active missing' }
    $act = $members['active']
    if ($act['Kind'] -ne 'bool') { Fail 'active not boolean' }
    if ($act['Text'] -ceq 'false') { exit 0 }

    if (-not $members.ContainsKey('attempts')) { Fail 'attempts missing' }
    $att = $members['attempts']
    if ($att['Kind'] -ne 'num' -or -not $att['IsInt']) { Fail 'attempts not integer' }
    if ($att['Text'] -ceq '6') { exit 0 }

    $t = $script:txt
    $new = $t.Substring(0, $att['Start']) + '6' + $t.Substring($att['End'])
    [IO.File]::WriteAllBytes($file, $latin.GetBytes($new))
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
