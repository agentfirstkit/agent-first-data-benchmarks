$ErrorActionPreference = 'Stop'

function Fail([string]$msg) {
    [Console]::Error.WriteLine('error: ' + $msg)
    exit 1
}

Add-Type -AssemblyName System.Web.Extensions

function Read-JsonObject([string]$path) {
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $start = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $start = 3 }
    $strict = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $strict.GetString($bytes, $start, $bytes.Length - $start)
    $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $ser.MaxJsonLength = [int]::MaxValue
    $ser.RecursionLimit = 1000
    $obj = $ser.DeserializeObject($text)
    if (-not ($obj -is [System.Collections.IDictionary])) { throw ('not a JSON object: ' + $path) }
    return ,$obj
}

function Get-Flag($dict, [string]$key, [string]$where) {
    if (-not $dict.ContainsKey($key)) { throw ('missing ' + $key + ' in ' + $where) }
    $v = $dict[$key]
    if (-not ($v -is [bool])) { throw ($key + ' is not boolean in ' + $where) }
    return [bool]$v
}

function Escape-Json([string]$s) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $len = $s.Length
    $i = 0
    while ($i -lt $len) {
        $code = [int]$s[$i]
        if ($code -ge 0xD800 -and $code -le 0xDBFF -and ($i + 1) -lt $len) {
            $next = [int]$s[$i + 1]
            if ($next -ge 0xDC00 -and $next -le 0xDFFF) {
                [void]$sb.Append($s[$i]).Append($s[$i + 1])
                $i += 2
                continue
            }
        }
        if ($code -ge 0xD800 -and $code -le 0xDFFF) {
            [void]$sb.Append(('\u{0:x4}' -f $code))
        }
        elseif ($code -eq 34) { [void]$sb.Append('\"') }
        elseif ($code -eq 92) { [void]$sb.Append('\\') }
        elseif ($code -eq 8) { [void]$sb.Append('\b') }
        elseif ($code -eq 9) { [void]$sb.Append('\t') }
        elseif ($code -eq 10) { [void]$sb.Append('\n') }
        elseif ($code -eq 12) { [void]$sb.Append('\f') }
        elseif ($code -eq 13) { [void]$sb.Append('\r') }
        elseif ($code -lt 0x20) { [void]$sb.Append(('\u{0:x4}' -f $code)) }
        else { [void]$sb.Append([char]$code) }
        $i++
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

try {
    if ($args.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
    $rootArg = [string]$args[0]
    if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Fail 'ROOT is not a directory' }
    $root = (Resolve-Path -LiteralPath $rootArg).ProviderPath

    # policy gate
    $policy = Read-JsonObject ([System.IO.Path]::Combine($root, 'policy.json'))
    $enabled = Get-Flag $policy 'enabled' 'policy.json'
    if (-not $enabled) { exit 0 }

    # health selection
    $primary = Read-JsonObject ([System.IO.Path]::Combine($root, 'primary.json'))
    $pHealthy = Get-Flag $primary 'healthy' 'primary.json'
    if ($pHealthy) {
        $sel = 'primary'
    }
    else {
        $backup = Read-JsonObject ([System.IO.Path]::Combine($root, 'backup.json'))
        $bHealthy = Get-Flag $backup 'healthy' 'backup.json'
        if ($bHealthy) { $sel = 'backup' } else { Fail 'neither source is healthy' }
    }

    # scan selected directory
    $dir = [System.IO.Path]::Combine($root, $sel)
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { Fail ('missing directory ' + $sel) }
    $names = New-Object 'System.Collections.Generic.HashSet[string]'
    $files = @(Get-ChildItem -LiteralPath $dir -Force | Where-Object { -not $_.PSIsContainer -and $_.Name -cmatch '\.json$' })
    foreach ($f in $files) {
        $doc = Read-JsonObject $f.FullName
        $live = Get-Flag $doc 'live' $f.Name
        if (-not $doc.ContainsKey('name')) { throw ('missing name in ' + $f.Name) }
        $nm = $doc['name']
        if (-not ($nm -is [string]) -or $nm.Length -eq 0) { throw ('name invalid in ' + $f.Name) }
        if ($live) { [void]$names.Add([string]$nm) }
    }

    $arr = New-Object 'string[]' $names.Count
    $names.CopyTo($arr)
    [Array]::Sort($arr, [System.StringComparer]::Ordinal)

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('[')
    for ($k = 0; $k -lt $arr.Length; $k++) {
        if ($k -gt 0) { [void]$sb.Append(',') }
        [void]$sb.Append((Escape-Json $arr[$k]))
    }
    [void]$sb.Append(']')
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($sb.ToString())

    # write atomically
    $outPath = [System.IO.Path]::Combine($root, 'routes.json')
    if (Test-Path -LiteralPath $outPath -PathType Container) { Fail 'routes.json is a directory' }
    $tmp = [System.IO.Path]::Combine($root, ('.routes-' + [guid]::NewGuid().ToString('N') + '.tmp'))
    $bak = [System.IO.Path]::Combine($root, ('.routes-' + [guid]::NewGuid().ToString('N') + '.bak'))
    try {
        [System.IO.File]::WriteAllBytes($tmp, $bytes)
        if ([System.IO.File]::Exists($outPath)) {
            [System.IO.File]::Replace($tmp, $outPath, $bak)
        }
        else {
            [System.IO.File]::Move($tmp, $outPath)
        }
    }
    finally {
        if ([System.IO.File]::Exists($tmp)) { [System.IO.File]::Delete($tmp) }
        if ([System.IO.File]::Exists($bak)) { [System.IO.File]::Delete($bak) }
    }
    exit 0
}
catch {
    Fail $_.Exception.Message
}
