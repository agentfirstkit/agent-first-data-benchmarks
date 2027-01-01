$ErrorActionPreference = 'Stop'

function Fail([string]$Message) {
    [Console]::Error.WriteLine("error: $Message")
    exit 1
}

# Runs afdata with literal arguments; returns exit code and stdout text.
function Invoke-Afd([string[]]$CmdArgs) {
    $output = & afdata @CmdArgs
    $code = $LASTEXITCODE
    $text = (@($output) | ForEach-Object { "$_" }) -join "`n"
    return [pscustomobject]@{ Code = $code; Text = $text }
}

function Test-Reparse($Item) {
    return (($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Get-RegularFile([string]$Root, [string]$Name) {
    $p = [IO.Path]::Combine($Root, $Name)
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { Fail "missing regular file $Name" }
    $it = Get-Item -LiteralPath $p -Force
    if (Test-Reparse $it) { Fail "link not allowed: $Name" }
    return $it.FullName
}

function Skip-Ws([byte[]]$B, [int]$P) {
    while ($true) {
        if ($P -ge $B.Length) { throw 'unexpected end' }
        $c = $B[$P]
        if ($c -eq 0x20 -or $c -eq 0x09 -or $c -eq 0x0A -or $c -eq 0x0D) { $P++ } else { return $P }
    }
}

function Skip-String([byte[]]$B, [int]$P) {
    $i = $P + 1
    while ($true) {
        if ($i -ge $B.Length) { throw 'unterminated string' }
        $c = $B[$i]
        if ($c -eq 0x5C) { $i += 2; continue }
        if ($c -eq 0x22) { return ($i + 1) }
        $i++
    }
}

function Skip-Value([byte[]]$B, [int]$P) {
    $c = $B[$P]
    if ($c -eq 0x22) { return (Skip-String $B $P) }
    if ($c -eq 0x7B -or $c -eq 0x5B) {
        $depth = 0
        $i = $P
        while ($true) {
            if ($i -ge $B.Length) { throw 'unterminated container' }
            $d = $B[$i]
            if ($d -eq 0x22) { $i = Skip-String $B $i; continue }
            if ($d -eq 0x7B -or $d -eq 0x5B) { $depth++ }
            elseif ($d -eq 0x7D -or $d -eq 0x5D) { $depth-- }
            $i++
            if ($depth -eq 0) { return $i }
        }
    }
    $i = $P
    while ($i -lt $B.Length) {
        $d = $B[$i]
        if ($d -eq 0x20 -or $d -eq 0x09 -or $d -eq 0x0A -or $d -eq 0x0D -or $d -eq 0x2C -or $d -eq 0x7D -or $d -eq 0x5D) { break }
        $i++
    }
    return $i
}

function Unescape-Json([string]$S) {
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    while ($i -lt $S.Length) {
        $ch = [string]$S[$i]
        if ($ch -ne '\') { [void]$sb.Append($ch); $i++; continue }
        $i++
        $e = [string]$S[$i]
        if ($e -eq 'b') { [void]$sb.Append([char]8) }
        elseif ($e -eq 'f') { [void]$sb.Append([char]12) }
        elseif ($e -eq 'n') { [void]$sb.Append([char]10) }
        elseif ($e -eq 'r') { [void]$sb.Append([char]13) }
        elseif ($e -eq 't') { [void]$sb.Append([char]9) }
        elseif ($e -eq 'u') {
            $hex = $S.Substring($i + 1, 4)
            [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
            $i += 4
        }
        else { [void]$sb.Append($e) }
        $i++
    }
    return $sb.ToString()
}

# Returns top-level members with decoded key and raw value span [Start, End).
function Get-TopMembers([byte[]]$B) {
    $members = New-Object System.Collections.ArrayList
    $pos = 0
    if ($B.Length -ge 3 -and $B[0] -eq 0xEF -and $B[1] -eq 0xBB -and $B[2] -eq 0xBF) { $pos = 3 }
    $pos = Skip-Ws $B $pos
    if ($B[$pos] -ne 0x7B) { throw 'top level is not an object' }
    $pos++
    while ($true) {
        $pos = Skip-Ws $B $pos
        if ($B[$pos] -eq 0x7D) { break }
        if ($B[$pos] -ne 0x22) { throw 'expected key' }
        $ks = $pos
        $ke = Skip-String $B $pos
        $key = Unescape-Json ([Text.Encoding]::UTF8.GetString($B, $ks + 1, $ke - $ks - 2))
        $pos = Skip-Ws $B $ke
        if ($B[$pos] -ne 0x3A) { throw 'expected colon' }
        $pos = Skip-Ws $B ($pos + 1)
        $vs = $pos
        $pos = Skip-Value $B $pos
        [void]$members.Add([pscustomobject]@{ Key = $key; Start = $vs; End = $pos })
        $pos = Skip-Ws $B $pos
        if ($B[$pos] -eq 0x2C) { $pos++; continue }
        if ($B[$pos] -eq 0x7D) { break }
        throw 'expected separator'
    }
    return ,$members
}

function Get-ModeState([string]$File) {
    $rt = Invoke-Afd @('type', $File, '--raw')
    if ($rt.Code -ne 0 -or $rt.Text -ne 'object') { Fail "$File root is not an object" }
    $mt = Invoke-Afd @('type', $File, '/mode', '--raw')
    if ($mt.Code -ne 0 -or $mt.Text -ne 'string') { Fail "$File mode is not a top-level string" }
    $leg = Invoke-Afd @('bool', 'equals', $File, '/mode', '--equals-text', 'legacy', '--raw')
    if ($leg.Code -ne 0) { Fail "$File mode check failed" }
    if ($leg.Text -eq 'true') {
        $rdt = Invoke-Afd @('type', $File, '/ready', '--raw')
        if ($rdt.Code -ne 0 -or $rdt.Text -ne 'boolean') { Fail "$File ready is not a boolean" }
        $rdy = Invoke-Afd @('bool', 'equals', $File, '/ready', '--equals-json', 'true', '--raw')
        if ($rdy.Code -ne 0 -or $rdy.Text -ne 'true') { Fail "$File ready is not true" }
        return 'legacy'
    }
    $mod = Invoke-Afd @('bool', 'equals', $File, '/mode', '--equals-text', 'modern', '--raw')
    if ($mod.Code -ne 0) { Fail "$File mode check failed" }
    if ($mod.Text -eq 'true') { return 'modern' }
    Fail "$File mode is neither legacy nor modern"
}

function Build-Upgraded([string]$File) {
    $bytes = [IO.File]::ReadAllBytes($File)
    $members = Get-TopMembers $bytes
    $found = $null
    $count = 0
    foreach ($m in $members) {
        if ($m.Key -ceq 'mode') { $found = $m; $count++ }
    }
    if ($count -ne 1) { Fail "$File must have exactly one top-level mode" }
    $repl = [Text.Encoding]::ASCII.GetBytes('"modern"')
    $ms = New-Object System.IO.MemoryStream
    $ms.Write($bytes, 0, $found.Start)
    $ms.Write($repl, 0, $repl.Length)
    $ms.Write($bytes, $found.End, $bytes.Length - $found.End)
    return $ms.ToArray()
}

try {
    if ($args.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
    $rootArg = [string]$args[0]
    if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Fail 'ROOT is not a directory' }
    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if (Test-Reparse $rootItem) { Fail 'ROOT is a link' }
    $root = $rootItem.FullName

    $release = Get-RegularFile $root 'release.json'
    $authType = Invoke-Afd @('type', $release, '/authorized', '--raw')
    if ($authType.Code -ne 0 -or $authType.Text -ne 'boolean') { Fail 'authorized is not a boolean' }
    $auth = Invoke-Afd @('bool', 'equals', $release, '/authorized', '--equals-json', 'true', '--raw')
    if ($auth.Code -ne 0) { Fail 'authorized check failed' }
    if ($auth.Text -ne 'true') { exit 0 }

    $names = @('app.json', 'worker.json')
    $plans = @()
    foreach ($name in $names) {
        $file = Get-RegularFile $root $name
        $state = Get-ModeState $file
        if ($state -eq 'legacy') {
            $plans += [pscustomobject]@{ File = $file; Bytes = (Build-Upgraded $file) }
        }
    }

    foreach ($plan in $plans) {
        $tmp = [IO.Path]::Combine($root, ('.upgrade-' + [guid]::NewGuid().ToString('N') + '.tmp'))
        try {
            [IO.File]::WriteAllBytes($tmp, $plan.Bytes)
            Move-Item -LiteralPath $tmp -Destination $plan.File -Force
        }
        finally {
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
        }
        $chk = Invoke-Afd @('bool', 'equals', $plan.File, '/mode', '--equals-text', 'modern', '--raw')
        if ($chk.Code -ne 0 -or $chk.Text -ne 'true') { Fail 'post-write verification failed' }
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine("error: $($_.Exception.Message)")
    exit 1
}
