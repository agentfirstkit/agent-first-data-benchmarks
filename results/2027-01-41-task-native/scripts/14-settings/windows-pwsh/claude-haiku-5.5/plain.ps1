$ErrorActionPreference = 'Stop'

$script:Text = ''
$script:Len = 0
$script:Pos = 0
$script:NumRe = New-Object System.Text.RegularExpressions.Regex('\G-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')

function Stop-Run([string]$Message) {
    [Console]::Error.WriteLine('error: ' + $Message)
    exit 1
}

function Test-Link([string]$Path) {
    $a = [IO.File]::GetAttributes($Path)
    return (($a -band [IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Skip-Ws {
    while ($script:Pos -lt $script:Len) {
        $code = [int]$script:Text[$script:Pos]
        if ($code -eq 32 -or $code -eq 9 -or $code -eq 10 -or $code -eq 13) {
            $script:Pos++
        }
        else {
            break
        }
    }
}

function Peek-Char {
    if ($script:Pos -lt $script:Len) { return [string]$script:Text[$script:Pos] }
    return $null
}

function New-Node([string]$Type, $Value, [int]$Start) {
    return [pscustomobject]@{ Type = $Type; Value = $Value; Start = $Start; End = $script:Pos }
}

function Read-String {
    $script:Pos++
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($script:Pos -ge $script:Len) { throw 'unterminated string' }
        $code = [int]$script:Text[$script:Pos]
        if ($code -eq 34) {
            $script:Pos++
            return $sb.ToString()
        }
        if ($code -lt 32) { throw 'control character in string' }
        if ($code -ne 92) {
            [void]$sb.Append([char]$code)
            $script:Pos++
            continue
        }
        if ($script:Pos + 1 -ge $script:Len) { throw 'unterminated escape' }
        $e = [int]$script:Text[$script:Pos + 1]
        $script:Pos += 2
        if ($e -eq 34 -or $e -eq 92 -or $e -eq 47) { [void]$sb.Append([char]$e) }
        elseif ($e -eq 98) { [void]$sb.Append([char]8) }
        elseif ($e -eq 102) { [void]$sb.Append([char]12) }
        elseif ($e -eq 110) { [void]$sb.Append([char]10) }
        elseif ($e -eq 114) { [void]$sb.Append([char]13) }
        elseif ($e -eq 116) { [void]$sb.Append([char]9) }
        elseif ($e -eq 117) {
            if ($script:Pos + 4 -gt $script:Len) { throw 'bad unicode escape' }
            $hex = $script:Text.Substring($script:Pos, 4)
            if ($hex -cnotmatch '^[0-9A-Fa-f]{4}$') { throw 'bad unicode escape' }
            [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
            $script:Pos += 4
        }
        else { throw 'bad escape' }
    }
}

function Read-Object([int]$Depth) {
    if ($Depth -gt 256) { throw 'nesting too deep' }
    $start = $script:Pos
    $script:Pos++
    $pairs = New-Object 'System.Collections.Generic.List[object]'
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    Skip-Ws
    if ((Peek-Char) -eq '}') {
        $script:Pos++
        return (New-Node 'object' $pairs $start)
    }
    while ($true) {
        Skip-Ws
        if ((Peek-Char) -ne '"') { throw 'expected key' }
        $key = Read-String
        if (-not $seen.Add($key)) { throw 'duplicate key' }
        Skip-Ws
        if ((Peek-Char) -ne ':') { throw 'expected colon' }
        $script:Pos++
        $child = Read-Value ($Depth + 1)
        $pairs.Add([pscustomobject]@{ Key = $key; Node = $child })
        Skip-Ws
        $c = Peek-Char
        if ($c -eq ',') { $script:Pos++; continue }
        if ($c -eq '}') { $script:Pos++; break }
        throw 'expected comma or close brace'
    }
    return (New-Node 'object' $pairs $start)
}

function Read-Array([int]$Depth) {
    if ($Depth -gt 256) { throw 'nesting too deep' }
    $start = $script:Pos
    $script:Pos++
    $items = New-Object 'System.Collections.Generic.List[object]'
    Skip-Ws
    if ((Peek-Char) -eq ']') {
        $script:Pos++
        return (New-Node 'array' $items $start)
    }
    while ($true) {
        $child = Read-Value ($Depth + 1)
        $items.Add($child)
        Skip-Ws
        $c = Peek-Char
        if ($c -eq ',') { $script:Pos++; continue }
        if ($c -eq ']') { $script:Pos++; break }
        throw 'expected comma or close bracket'
    }
    return (New-Node 'array' $items $start)
}

function Read-Value([int]$Depth) {
    Skip-Ws
    if ($script:Pos -ge $script:Len) { throw 'unexpected end of input' }
    $start = $script:Pos
    $code = [int]$script:Text[$script:Pos]
    if ($code -eq 123) { return (Read-Object $Depth) }
    if ($code -eq 91) { return (Read-Array $Depth) }
    if ($code -eq 34) {
        $s = Read-String
        return (New-Node 'string' $s $start)
    }
    if ($code -eq 116 -or $code -eq 102 -or $code -eq 110) {
        if ($code -eq 116) { $word = 'true' } elseif ($code -eq 102) { $word = 'false' } else { $word = 'null' }
        if ($script:Pos + $word.Length -gt $script:Len -or
            [string]::CompareOrdinal($script:Text, $script:Pos, $word, 0, $word.Length) -ne 0) {
            throw 'bad literal'
        }
        $script:Pos += $word.Length
        if ($code -eq 116) { return (New-Node 'bool' $true $start) }
        if ($code -eq 102) { return (New-Node 'bool' $false $start) }
        return (New-Node 'null' $null $start)
    }
    if ($code -eq 45 -or ($code -ge 48 -and $code -le 57)) {
        $m = $script:NumRe.Match($script:Text, $script:Pos)
        if (-not $m.Success -or $m.Index -ne $script:Pos) { throw 'bad number' }
        $script:Pos += $m.Length
        return (New-Node 'number' $m.Value $start)
    }
    throw 'unexpected character'
}

function Get-MemberNode($Obj, [string]$Name) {
    if ($null -eq $Obj -or $Obj.Type -ne 'object') { return $null }
    foreach ($pair in $Obj.Value) {
        if ([string]::Equals($pair.Key, $Name, [StringComparison]::Ordinal)) { return $pair.Node }
    }
    return $null
}

try {
    $argList = @($args)
    if ($argList.Count -ne 1) { Stop-Run 'expected exactly one argument: ROOT' }
    $rootArg = [string]$argList[0]
    if ($rootArg.Trim().Length -eq 0) { Stop-Run 'ROOT is empty' }

    $cwd = (Get-Location -PSProvider FileSystem).ProviderPath
    $root = [IO.Path]::GetFullPath([IO.Path]::Combine($cwd, $rootArg))
    if (-not [IO.Directory]::Exists($root)) { Stop-Run 'ROOT is not a directory' }
    if (Test-Link $root) { Stop-Run 'ROOT is a link' }

    $file = [IO.Path]::Combine($root, 'settings.json')
    if (-not [IO.File]::Exists($file)) { Stop-Run 'settings.json is missing or not a regular file' }
    if (Test-Link $file) { Stop-Run 'settings.json is a link' }

    $bytes = [IO.File]::ReadAllBytes($file)
    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    $script:Text = $enc.GetString($bytes)
    $script:Len = $script:Text.Length
    $script:Pos = 0
    if ($script:Len -gt 0 -and [int]$script:Text[0] -eq 0xFEFF) { $script:Pos = 1 }

    $doc = Read-Value 0
    Skip-Ws
    if ($script:Pos -ne $script:Len) { Stop-Run 'trailing data after JSON document' }
    if ($doc.Type -ne 'object') { Stop-Run 'top-level JSON value is not an object' }

    $syncNode = Get-MemberNode $doc 'sync'
    if ($null -eq $syncNode) { Stop-Run 'missing /sync' }
    if ($syncNode.Type -ne 'object') { Stop-Run '/sync is not an object' }
    $enabledNode = Get-MemberNode $syncNode 'enabled'
    if ($null -eq $enabledNode) { Stop-Run 'missing /sync/enabled' }
    if ($enabledNode.Type -ne 'bool') { Stop-Run '/sync/enabled is not a boolean' }
    if ($enabledNode.Value -eq $true) { exit 0 }

    $s = $enabledNode.Start
    $e = $enabledNode.End
    if (($e - $s) -ne 5 -or $script:Text.Substring($s, 5) -cne 'false') {
        Stop-Run 'unexpected token span for /sync/enabled'
    }
    $newText = $script:Text.Substring(0, $s) + 'true' + $script:Text.Substring($e)
    $outBytes = $enc.GetBytes($newText)

    [IO.File]::WriteAllBytes($file, $outBytes)
    exit 0
}
catch {
    Stop-Run $_.Exception.Message
}
