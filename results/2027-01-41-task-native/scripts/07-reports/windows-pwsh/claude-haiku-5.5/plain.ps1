$ErrorActionPreference = 'Stop'

function Stop-Invalid([string]$Message) {
    throw ('invalid input: ' + $Message)
}

function Test-Link($Item) {
    return (($Item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
}

# ---- Strict JSON parser (decoded keys, duplicate keys rejected) ----
$script:J = ''
$script:P = 0
$script:NumRe = New-Object System.Text.RegularExpressions.Regex('\G-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')
$script:HexRe = New-Object System.Text.RegularExpressions.Regex('\G[0-9a-fA-F]{4}')

function Get-Cur {
    if ($script:P -ge $script:J.Length) { return -1 }
    return [int][char]$script:J[$script:P]
}

function Skip-Ws {
    while ($true) {
        $c = Get-Cur
        if ($c -eq 32 -or $c -eq 9 -or $c -eq 10 -or $c -eq 13) { $script:P++ } else { return }
    }
}

function Expect-Char([int]$Code) {
    if ((Get-Cur) -ne $Code) { Stop-Invalid 'syntax' }
    $script:P++
}

function Read-Literal([string]$Lit) {
    if (($script:P + $Lit.Length) -gt $script:J.Length -or
        [string]::CompareOrdinal($script:J, $script:P, $Lit, 0, $Lit.Length) -ne 0) {
        Stop-Invalid 'literal'
    }
    $script:P += $Lit.Length
}

function Read-HexU {
    $m = $script:HexRe.Match($script:J, $script:P)
    if (-not $m.Success) { Stop-Invalid 'escape' }
    $script:P += 4
    return [Convert]::ToInt32($m.Value, 16)
}

function Parse-String {
    Expect-Char 34
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        $c = Get-Cur
        if ($c -lt 0) { Stop-Invalid 'unterminated string' }
        if ($c -eq 34) { $script:P++; return $sb.ToString() }
        if ($c -lt 32) { Stop-Invalid 'control character' }
        if ($c -ne 92) {
            [void]$sb.Append([char]$c)
            $script:P++
            continue
        }
        $script:P++
        $e = Get-Cur
        if ($e -lt 0) { Stop-Invalid 'escape' }
        $script:P++
        switch ($e) {
            34 { [void]$sb.Append('"') }
            92 { [void]$sb.Append('\') }
            47 { [void]$sb.Append('/') }
            98 { [void]$sb.Append([char]8) }
            102 { [void]$sb.Append([char]12) }
            110 { [void]$sb.Append([char]10) }
            114 { [void]$sb.Append([char]13) }
            116 { [void]$sb.Append([char]9) }
            117 {
                $u = Read-HexU
                if ($u -ge 0xD800 -and $u -le 0xDBFF) {
                    if ((Get-Cur) -ne 92) { Stop-Invalid 'surrogate' }
                    $script:P++
                    if ((Get-Cur) -ne 117) { Stop-Invalid 'surrogate' }
                    $script:P++
                    $lo = Read-HexU
                    if ($lo -lt 0xDC00 -or $lo -gt 0xDFFF) { Stop-Invalid 'surrogate' }
                    [void]$sb.Append([char]$u)
                    [void]$sb.Append([char]$lo)
                } elseif ($u -ge 0xDC00 -and $u -le 0xDFFF) {
                    Stop-Invalid 'surrogate'
                } else {
                    [void]$sb.Append([char]$u)
                }
            }
            default { Stop-Invalid 'escape' }
        }
    }
}

function Parse-Array {
    Expect-Char 91
    $list = New-Object System.Collections.ArrayList
    Skip-Ws
    if ((Get-Cur) -eq 93) { $script:P++; return ,$list }
    while ($true) {
        $v = Parse-Value
        [void]$list.Add($v)
        Skip-Ws
        $c = Get-Cur
        if ($c -eq 44) { $script:P++; continue }
        if ($c -eq 93) { $script:P++; return ,$list }
        Stop-Invalid 'array syntax'
    }
}

function Parse-Object {
    Expect-Char 123
    $dict = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)
    Skip-Ws
    if ((Get-Cur) -eq 125) { $script:P++; return ,$dict }
    while ($true) {
        Skip-Ws
        if ((Get-Cur) -ne 34) { Stop-Invalid 'object key' }
        $k = Parse-String
        Skip-Ws
        Expect-Char 58
        $v = Parse-Value
        if ($dict.ContainsKey($k)) { Stop-Invalid 'duplicate key' }
        $dict.Add($k, $v)
        Skip-Ws
        $c = Get-Cur
        if ($c -eq 44) { $script:P++; continue }
        if ($c -eq 125) { $script:P++; return ,$dict }
        Stop-Invalid 'object syntax'
    }
}

function Parse-Value {
    Skip-Ws
    $c = Get-Cur
    if ($c -eq 123) { return ,(Parse-Object) }
    if ($c -eq 91) { return ,(Parse-Array) }
    if ($c -eq 34) { return (Parse-String) }
    if ($c -eq 116) { Read-Literal 'true'; return $true }
    if ($c -eq 102) { Read-Literal 'false'; return $false }
    if ($c -eq 110) { Read-Literal 'null'; return [DBNull]::Value }
    if (($c -ge 48 -and $c -le 57) -or $c -eq 45) {
        $m = $script:NumRe.Match($script:J, $script:P)
        if (-not $m.Success) { Stop-Invalid 'number' }
        $script:P += $m.Length
        return [DBNull]::Value
    }
    Stop-Invalid 'value'
}

function Encode-JsonString([string]$Text) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if ($code -eq 34) { [void]$sb.Append('\"') }
        elseif ($code -eq 92) { [void]$sb.Append('\\') }
        elseif ($code -eq 8) { [void]$sb.Append('\b') }
        elseif ($code -eq 9) { [void]$sb.Append('\t') }
        elseif ($code -eq 10) { [void]$sb.Append('\n') }
        elseif ($code -eq 12) { [void]$sb.Append('\f') }
        elseif ($code -eq 13) { [void]$sb.Append('\r') }
        elseif ($code -lt 32) { [void]$sb.Append(('\u{0:x4}' -f $code)) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

# ---- Main ----
try {
    if ($args.Count -lt 1) { Stop-Invalid 'missing ROOT argument' }
    $rootArg = [string]$args[0]

    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if (-not $rootItem.PSIsContainer) { Stop-Invalid 'ROOT is not a directory' }
    if (Test-Link $rootItem) { Stop-Invalid 'ROOT is a link' }

    $inPath = [System.IO.Path]::Combine($rootItem.FullName, 'in')
    $inItem = Get-Item -LiteralPath $inPath -Force
    if (-not $inItem.PSIsContainer) { Stop-Invalid 'in is not a directory' }
    if (Test-Link $inItem) { Stop-Invalid 'in is a link' }

    $entries = @(Get-ChildItem -LiteralPath $inItem.FullName -Force)
    $files = @($entries | Where-Object {
        (-not $_.PSIsContainer) -and $_.Name.EndsWith('.json', [System.StringComparison]::Ordinal)
    })

    $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $ids = New-Object 'System.Collections.Generic.List[string]'

    foreach ($f in $files) {
        if (Test-Link $f) { Stop-Invalid 'input file is a link' }
        $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
        $off = 0
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $off = 3 }
        $text = $utf8.GetString($bytes, $off, $bytes.Length - $off)

        $script:J = $text
        $script:P = 0
        $report = Parse-Value
        Skip-Ws
        if ((Get-Cur) -ne -1) { Stop-Invalid ('trailing data in ' + $f.Name) }

        if (-not ($report -is [System.Collections.Generic.Dictionary[string,object]])) {
            Stop-Invalid ('not an object: ' + $f.Name)
        }
        if (-not ($report.ContainsKey('id') -and $report.ContainsKey('ok'))) {
            Stop-Invalid ('missing id or ok: ' + $f.Name)
        }
        $idVal = $report['id']
        $okVal = $report['ok']
        if (-not ($idVal -is [string]) -or $idVal.Length -eq 0) {
            Stop-Invalid ('bad id: ' + $f.Name)
        }
        if (-not ($okVal -is [bool])) {
            Stop-Invalid ('bad ok: ' + $f.Name)
        }
        if ($okVal) { $ids.Add($idVal) }
    }

    $ids.Sort([System.StringComparer]::Ordinal)

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('[')
    for ($i = 0; $i -lt $ids.Count; $i++) {
        if ($i -gt 0) { [void]$sb.Append(',') }
        [void]$sb.Append((Encode-JsonString $ids[$i]))
    }
    [void]$sb.Append(']')

    $outBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($sb.ToString())
    $resultPath = [System.IO.Path]::Combine($rootItem.FullName, 'result.json')
    if (Test-Path -LiteralPath $resultPath) {
        $existing = Get-Item -LiteralPath $resultPath -Force
        if ($existing.PSIsContainer -or (Test-Link $existing)) { Stop-Invalid 'result.json is not a regular file' }
    }
    [System.IO.File]::WriteAllBytes($resultPath, $outBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
