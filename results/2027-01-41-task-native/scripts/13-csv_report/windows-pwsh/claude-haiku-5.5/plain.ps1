$ErrorActionPreference = 'Stop'

$Q = [char]34
$COMMA = [char]44
$LF = [char]10
$CRC = [char]13

function Test-PlainDir([string]$p) {
    if (-not [IO.Directory]::Exists($p)) { return $false }
    $a = [IO.File]::GetAttributes($p)
    return (($a -band [IO.FileAttributes]::ReparsePoint) -eq 0)
}

function Test-PlainFile([string]$p) {
    if (-not [IO.File]::Exists($p)) { return $false }
    $a = [IO.File]::GetAttributes($p)
    return (($a -band [IO.FileAttributes]::ReparsePoint) -eq 0)
}

function Get-JsonString([string]$s) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append($Q)
    foreach ($c in $s.ToCharArray()) {
        $code = [int]$c
        if ($c -eq $Q) { [void]$sb.Append('\"') }
        elseif ($code -eq 92) { [void]$sb.Append('\\') }
        elseif ($code -eq 10) { [void]$sb.Append('\n') }
        elseif ($code -eq 13) { [void]$sb.Append('\r') }
        elseif ($code -eq 9) { [void]$sb.Append('\t') }
        elseif ($code -eq 8) { [void]$sb.Append('\b') }
        elseif ($code -eq 12) { [void]$sb.Append('\f') }
        elseif ($code -lt 32) { [void]$sb.Append('\u{0:x4}' -f $code) }
        else { [void]$sb.Append($c) }
    }
    [void]$sb.Append($Q)
    return $sb.ToString()
}

try {
    $argList = @($args)
    if ($argList.Count -ne 1) { throw 'usage: solution.ps1 ROOT' }
    $rootArg = [string]$argList[0]
    if ($rootArg.Length -eq 0) { throw 'empty ROOT' }

    $cwd = (Get-Location).ProviderPath
    $root = [IO.Path]::GetFullPath([IO.Path]::Combine($cwd, $rootArg))
    if (-not (Test-PlainDir $root)) { throw 'ROOT is not a plain directory' }

    $csvPath = [IO.Path]::Combine($root, 'jobs.csv')
    $outPath = [IO.Path]::Combine($root, 'ready.json')
    if (-not (Test-PlainFile $csvPath)) { throw 'jobs.csv is missing or not a regular file' }
    if ([IO.Directory]::Exists($outPath)) { throw 'ready.json is a directory' }
    if ([IO.File]::Exists($outPath) -and -not (Test-PlainFile $outPath)) { throw 'ready.json is a link' }

    $bytes = [IO.File]::ReadAllBytes($csvPath)
    $enc = [Text.UTF8Encoding]::new($false, $true)
    $text = $enc.GetString($bytes)
    if ($text.Length -gt 0 -and [int]$text[0] -eq 0xFEFF) { $text = $text.Substring(1) }

    # Strict RFC4180-style parser (LF or CRLF record ends, optional final terminator)
    $rows = New-Object System.Collections.ArrayList
    $n = $text.Length
    $i = 0
    while ($i -lt $n) {
        $fields = New-Object System.Collections.ArrayList
        while ($true) {
            $sb = New-Object System.Text.StringBuilder
            if ($i -lt $n -and $text[$i] -eq $Q) {
                $i++
                $closed = $false
                while (-not $closed) {
                    if ($i -ge $n) { throw 'unterminated quoted field' }
                    $c = $text[$i]
                    if ($c -eq $Q) {
                        if (($i + 1) -lt $n -and $text[$i + 1] -eq $Q) {
                            [void]$sb.Append($Q); $i += 2
                        } else {
                            $i++; $closed = $true
                        }
                    } else {
                        [void]$sb.Append($c); $i++
                    }
                }
                if ($i -lt $n) {
                    $c = $text[$i]
                    if (-not ($c -eq $COMMA -or $c -eq $LF -or $c -eq $CRC)) { throw 'malformed quote after field' }
                }
            } else {
                while ($i -lt $n) {
                    $c = $text[$i]
                    if ($c -eq $COMMA -or $c -eq $LF -or $c -eq $CRC) { break }
                    if ($c -eq $Q) { throw 'stray quote in unquoted field' }
                    [void]$sb.Append($c); $i++
                }
            }
            [void]$fields.Add($sb.ToString())
            if ($i -ge $n) { break }
            $c = $text[$i]
            if ($c -eq $COMMA) { $i++; continue }
            if ($c -eq $LF) { $i++; break }
            if (($i + 1) -ge $n -or $text[$i + 1] -ne $LF) { throw 'bare CR' }
            $i += 2
            break
        }
        [void]$rows.Add($fields)
    }

    if ($rows.Count -eq 0) { throw 'missing header' }
    $header = $rows[0]
    $width = $header.Count
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    foreach ($h in $header) {
        if ($h.Length -eq 0) { throw 'empty header name' }
        if (-not $seen.Add($h)) { throw 'duplicate header name' }
    }
    $idIdx = -1; $stateIdx = -1; $titleIdx = -1
    for ($k = 0; $k -lt $width; $k++) {
        if ($header[$k] -ceq 'id') { $idIdx = $k }
        elseif ($header[$k] -ceq 'state') { $stateIdx = $k }
        elseif ($header[$k] -ceq 'title') { $titleIdx = $k }
    }
    if ($idIdx -lt 0 -or $stateIdx -lt 0 -or $titleIdx -lt 0) { throw 'missing required column' }

    for ($r = 1; $r -lt $rows.Count; $r++) {
        if ($rows[$r].Count -ne $width) { throw 'row width mismatch' }
    }

    $items = New-Object System.Collections.ArrayList
    for ($r = 1; $r -lt $rows.Count; $r++) {
        $row = $rows[$r]
        if ([string]::Equals($row[$stateIdx], 'ready', [StringComparison]::Ordinal)) {
            [void]$items.Add(('{"id": ' + (Get-JsonString $row[$idIdx]) + ', "title": ' + (Get-JsonString $row[$titleIdx]) + '}'))
        }
    }

    if ($items.Count -eq 0) {
        $json = "[]`n"
    } else {
        $json = "[`n  " + [string]::Join(",`n  ", [string[]]$items.ToArray()) + "`n]`n"
    }

    $outBytes = ([Text.UTF8Encoding]::new($false)).GetBytes($json)
    [IO.File]::WriteAllBytes($outPath, $outBytes)
    exit 0
} catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
