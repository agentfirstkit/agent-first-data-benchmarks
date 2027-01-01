Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$script:S = ''
$script:P = 0

function Fail-Input([string]$Message) {
    [Console]::Error.WriteLine('error: ' + $Message)
    exit 1
}

function New-Node([string]$Type, [int]$Start, [int]$End, [bool]$IsInt, $Entries) {
    return [pscustomobject]@{ Type = $Type; Start = $Start; End = $End; IsInt = $IsInt; Entries = $Entries }
}

function Get-Cur {
    if ($script:P -lt $script:S.Length) { return $script:S[$script:P] }
    return $null
}

function Test-Digit($Ch) {
    if ($null -eq $Ch) { return $false }
    $n = [int]$Ch
    return ($n -ge 48 -and $n -le 57)
}

function Skip-Ws {
    while ($script:P -lt $script:S.Length) {
        $ch = $script:S[$script:P]
        $n = [int]$ch
        if ($n -eq 32 -or $n -eq 9 -or $n -eq 10 -or $n -eq 13) { $script:P++ } else { break }
    }
}

function Match-Lit([string]$Lit) {
    $len = $Lit.Length
    if ($script:P + $len -gt $script:S.Length) { return $false }
    if ([string]::CompareOrdinal($script:S, $script:P, $Lit, 0, $len) -ne 0) { return $false }
    $script:P += $len
    return $true
}

function Read-String {
    # current char is the opening quote
    $script:P++
    $sb = New-Object System.Text.StringBuilder
    $len = $script:S.Length
    while ($true) {
        if ($script:P -ge $len) { throw 'unterminated string' }
        $ch = $script:S[$script:P]
        $n = [int]$ch
        if ($n -eq 34) { $script:P++; break }
        if ($n -lt 32) { throw 'control character in string' }
        if ($n -ne 92) { [void]$sb.Append($ch); $script:P++; continue }
        $script:P++
        if ($script:P -ge $len) { throw 'unterminated escape' }
        $esc = [int]($script:S[$script:P])
        switch ($esc) {
            34 { [void]$sb.Append('"') }
            92 { [void]$sb.Append('\') }
            47 { [void]$sb.Append('/') }
            98 { [void]$sb.Append([char]8) }
            102 { [void]$sb.Append([char]12) }
            110 { [void]$sb.Append([char]10) }
            114 { [void]$sb.Append([char]13) }
            116 { [void]$sb.Append([char]9) }
            117 {
                if ($script:P + 4 -ge $len) { throw 'short unicode escape' }
                $hex = $script:S.Substring($script:P + 1, 4)
                if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { throw 'bad unicode escape' }
                [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                $script:P += 4
            }
            default { throw 'invalid escape' }
        }
        $script:P++
    }
    return $sb.ToString()
}

function Read-Number {
    $start = $script:P
    $isInt = $true
    if ((Get-Cur) -eq '-') { $script:P++ }
    if (-not (Test-Digit (Get-Cur))) { throw 'invalid number' }
    if ((Get-Cur) -eq '0') {
        $script:P++
    } else {
        while (Test-Digit (Get-Cur)) { $script:P++ }
    }
    if ((Get-Cur) -eq '.') {
        $isInt = $false
        $script:P++
        if (-not (Test-Digit (Get-Cur))) { throw 'invalid fraction' }
        while (Test-Digit (Get-Cur)) { $script:P++ }
    }
    $ech = Get-Cur
    if ($ech -eq 'e' -or $ech -eq 'E') {
        $isInt = $false
        $script:P++
        $sch = Get-Cur
        if ($sch -eq '+' -or $sch -eq '-') { $script:P++ }
        if (-not (Test-Digit (Get-Cur))) { throw 'invalid exponent' }
        while (Test-Digit (Get-Cur)) { $script:P++ }
    }
    return New-Node 'number' $start $script:P $isInt $null
}

function Read-Object {
    $start = $script:P
    $script:P++
    $entries = New-Object System.Collections.ArrayList
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    Skip-Ws
    if ((Get-Cur) -eq '}') {
        $script:P++
        return New-Node 'object' $start $script:P $false $entries
    }
    while ($true) {
        Skip-Ws
        if ((Get-Cur) -ne '"') { throw 'expected object key' }
        $key = Read-String
        if (-not $seen.Add($key)) { throw 'duplicate key' }
        Skip-Ws
        if ((Get-Cur) -ne ':') { throw 'expected colon' }
        $script:P++
        $val = Read-Value
        [void]$entries.Add([pscustomobject]@{ Key = $key; Value = $val })
        Skip-Ws
        $ch = Get-Cur
        if ($ch -eq ',') { $script:P++; continue }
        if ($ch -eq '}') { $script:P++; break }
        throw 'expected comma or close brace'
    }
    return New-Node 'object' $start $script:P $false $entries
}

function Read-Array {
    $start = $script:P
    $script:P++
    $items = New-Object System.Collections.ArrayList
    Skip-Ws
    if ((Get-Cur) -eq ']') {
        $script:P++
        return New-Node 'array' $start $script:P $false $items
    }
    while ($true) {
        $item = Read-Value
        [void]$items.Add($item)
        Skip-Ws
        $ch = Get-Cur
        if ($ch -eq ',') { $script:P++; continue }
        if ($ch -eq ']') { $script:P++; break }
        throw 'expected comma or close bracket'
    }
    return New-Node 'array' $start $script:P $false $items
}

function Read-Value {
    Skip-Ws
    $ch = Get-Cur
    if ($null -eq $ch) { throw 'unexpected end of input' }
    if ($ch -eq '{') { return Read-Object }
    if ($ch -eq '[') { return Read-Array }
    if ($ch -eq '"') {
        $start = $script:P
        [void](Read-String)
        return New-Node 'string' $start $script:P $false $null
    }
    if ($ch -eq '-' -or (Test-Digit $ch)) { return Read-Number }
    $start = $script:P
    foreach ($lit in 'true', 'false', 'null') {
        if (Match-Lit $lit) { return New-Node 'literal' $start $script:P $false $null }
    }
    throw 'unexpected character'
}

function Get-Member-Node($Node, [string]$Name) {
    if ($null -eq $Node -or $Node.Type -ne 'object') { return $null }
    foreach ($ent in $Node.Entries) {
        if ([string]::Equals($ent.Key, $Name, [StringComparison]::Ordinal)) { return $ent.Value }
    }
    return $null
}

function Parse-Document([string]$Text) {
    $script:S = $Text
    $script:P = 0
    $doc = Read-Value
    Skip-Ws
    if ($script:P -ne $script:S.Length) { throw 'trailing data after JSON value' }
    return $doc
}

try {
    $argList = @($args)
    if ($argList.Count -ne 1) { Fail-Input 'expected exactly one argument: ROOT' }
    $rootArg = [string]$argList[0]
    if ($rootArg.Length -eq 0) { Fail-Input 'ROOT is empty' }

    $full = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine([System.IO.Directory]::GetCurrentDirectory(), $rootArg))
    if (-not [System.IO.Directory]::Exists($full)) { Fail-Input 'ROOT is not a directory' }
    $rattr = [int][System.IO.File]::GetAttributes($full)
    if (($rattr -band 0x400) -ne 0) { Fail-Input 'ROOT is a link' }

    $file = [System.IO.Path]::Combine($full, 'engine.json')
    if (-not [System.IO.File]::Exists($file)) { Fail-Input 'engine.json is missing or not a regular file' }
    $fattr = [int][System.IO.File]::GetAttributes($file)
    if (($fattr -band 0x400) -ne 0) { Fail-Input 'engine.json is a link' }

    $bytes = [System.IO.File]::ReadAllBytes($file)
    $off = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $off = 3 }
    $strict = [System.Text.UTF8Encoding]::new($false, $true)
    $src = $strict.GetString($bytes, $off, $bytes.Length - $off)

    $doc = Parse-Document $src
    if ($doc.Type -ne 'object') { Fail-Input 'top-level JSON value must be an object' }
    $limits = Get-Member-Node $doc 'limits'
    if ($null -eq $limits) { Fail-Input 'limits is missing' }
    if ($limits.Type -ne 'object') { Fail-Input 'limits must be an object' }
    $wn = Get-Member-Node $limits 'workers'
    if ($null -eq $wn) { Fail-Input 'limits.workers is missing' }
    if ($wn.Type -ne 'number' -or -not $wn.IsInt) { Fail-Input 'limits.workers must be a JSON integer' }

    $token = $src.Substring($wn.Start, $wn.End - $wn.Start)
    if ($token -ceq '12') { exit 0 }

    $newSrc = $src.Substring(0, $wn.Start) + '12' + $src.Substring($wn.End)

    # verify the edited text before touching the file
    $chk = Parse-Document $newSrc
    $chkLimits = Get-Member-Node $chk 'limits'
    $chkW = Get-Member-Node $chkLimits 'workers'
    $chkTok = $newSrc.Substring($chkW.Start, $chkW.End - $chkW.Start)
    if ($chkTok -cne '12') { throw 'verification failed' }

    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $body = $utf8.GetBytes($newSrc)
    $out = [byte[]]::new($off + $body.Length)
    if ($off -gt 0) { [Array]::Copy($bytes, 0, $out, 0, $off) }
    [Array]::Copy($body, 0, $out, $off, $body.Length)
    [System.IO.File]::WriteAllBytes($file, $out)
    exit 0
} catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
