$ErrorActionPreference = 'Stop'
$Q = [char]34
$TAB = [char]9
$LF = [char]10
$CR = [char]13

try {
    if ($args.Count -ne 2) {
        [Console]::Error.WriteLine('usage: solution.ps1 ROOT ID')
        exit 2
    }
    $rootArg = [string]$args[0]
    $idArg = [string]$args[1]

    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if (-not $rootItem.PSIsContainer) { throw 'ROOT is not a directory' }
    if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'ROOT is a link' }

    $jobsPath = [IO.Path]::Combine($rootItem.FullName, 'jobs.tsv')
    $jobsItem = Get-Item -LiteralPath $jobsPath -Force
    if ($jobsItem.PSIsContainer) { throw 'jobs.tsv is a directory' }
    if (($jobsItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'jobs.tsv is a link' }

    $bytes = [IO.File]::ReadAllBytes($jobsItem.FullName)
    $offset = 0
    $hasBom = $false
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $hasBom = $true
        $offset = 3
    }
    $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $utf8.GetString($bytes, $offset, $bytes.Length - $offset)
    $n = $text.Length

    # Parse all records (CSV-style quoting, tab separated, LF or CRLF endings)
    $records = New-Object System.Collections.ArrayList
    $i = 0
    while ($i -lt $n) {
        $fields = New-Object System.Collections.ArrayList
        while ($true) {
            $start = $i
            $quoted = $false
            $value = $null
            if ($i -lt $n -and $text[$i] -ceq $Q) {
                $quoted = $true
                $sb = New-Object System.Text.StringBuilder
                $i++
                $closed = $false
                while ($i -lt $n) {
                    $ch = $text[$i]
                    if ($ch -ceq $Q) {
                        if (($i + 1) -lt $n -and $text[$i + 1] -ceq $Q) {
                            [void]$sb.Append($Q)
                            $i += 2
                        }
                        else {
                            $closed = $true
                            $i++
                            break
                        }
                    }
                    else {
                        [void]$sb.Append($ch)
                        $i++
                    }
                }
                if (-not $closed) { throw 'unterminated quoted field' }
                $value = $sb.ToString()
            }
            else {
                $vs = $i
                while ($i -lt $n -and $text[$i] -cne $TAB -and $text[$i] -cne $LF -and $text[$i] -cne $CR) { $i++ }
                $value = $text.Substring($vs, $i - $vs)
            }
            $end = $i
            if ($i -lt $n) {
                $t = $text[$i]
                if ($t -ceq $CR) {
                    if (($i + 1) -ge $n -or $text[$i + 1] -cne $LF) { throw 'bare CR' }
                }
                elseif ($t -cne $TAB -and $t -cne $LF) {
                    throw 'malformed field'
                }
            }
            $f = [pscustomobject]@{ Start = $start; End = $end; Quoted = $quoted; Value = $value }
            [void]$fields.Add($f)
            if ($i -ge $n) { break }
            if ($text[$i] -ceq $TAB) { $i++; continue }
            if ($text[$i] -ceq $CR) { $i += 2 } else { $i++ }
            break
        }
        [void]$records.Add($fields)
    }

    if ($records.Count -lt 1) { throw 'missing header' }
    $header = $records[0]
    $names = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($h in $header) {
        if ([string]::IsNullOrEmpty($h.Value)) { throw 'empty header name' }
        if (-not $names.Add([string]$h.Value)) { throw 'duplicate header name' }
    }
    $idCol = -1
    $stateCol = -1
    for ($c = 0; $c -lt $header.Count; $c++) {
        if ($header[$c].Value -ceq 'id') { $idCol = $c }
        if ($header[$c].Value -ceq 'state') { $stateCol = $c }
    }
    if ($idCol -lt 0 -or $stateCol -lt 0) { throw 'missing id or state column' }

    $matchCount = 0
    $matchRow = $null
    for ($r = 1; $r -lt $records.Count; $r++) {
        $row = $records[$r]
        if ($row.Count -ne $header.Count) { throw 'wrong row width' }
        if ($row[$idCol].Value -ceq $idArg) {
            $matchCount++
            $matchRow = $row
        }
    }
    if ($matchCount -ne 1) { throw 'id does not match exactly one record' }

    $target = $matchRow[$stateCol]
    if ($target.Value -ceq 'done') { exit 0 }

    if ($target.Quoted) { $newRaw = $Q + 'done' + $Q } else { $newRaw = 'done' }
    $newText = $text.Substring(0, $target.Start) + $newRaw + $text.Substring($target.End)
    $outBytes = $utf8.GetBytes($newText)

    $ms = New-Object System.IO.MemoryStream
    if ($hasBom) { $ms.Write([byte[]](0xEF, 0xBB, 0xBF), 0, 3) }
    $ms.Write($outBytes, 0, $outBytes.Length)
    [IO.File]::WriteAllBytes($jobsItem.FullName, $ms.ToArray())
    $ms.Dispose()
    exit 0
}
catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
