$ErrorActionPreference = 'Stop'

function Test-Link($item) {
    return [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

try {
    $argv = @($args)
    if ($argv.Count -ne 2) { throw 'usage: solution.ps1 ROOT ID' }
    $rootArg = [string]$argv[0]
    $wantId = [string]$argv[1]

    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if (-not $rootItem.PSIsContainer) { throw 'ROOT is not a directory' }
    if (Test-Link $rootItem) { throw 'ROOT is a link' }

    $tsvPath = [IO.Path]::Combine($rootItem.FullName, 'jobs.tsv')
    $fileItem = Get-Item -LiteralPath $tsvPath -Force
    if ($fileItem.PSIsContainer) { throw 'jobs.tsv is not a regular file' }
    if (Test-Link $fileItem) { throw 'jobs.tsv is a link' }

    $bytes = [IO.File]::ReadAllBytes($tsvPath)
    $offset = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $offset = 3
    }
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $strictUtf8.GetString($bytes, $offset, $bytes.Length - $offset)
    $len = $text.Length

    # Scan CSV-style TSV records, recording the raw span of every field.
    $rows = New-Object System.Collections.ArrayList
    $pos = 0
    while ($pos -lt $len) {
        $fields = New-Object System.Collections.ArrayList
        $rowDone = $false
        while (-not $rowDone) {
            $fStart = $pos
            $quoted = $false
            $sb = New-Object System.Text.StringBuilder
            if ($pos -lt $len -and $text[$pos] -eq '"') {
                $quoted = $true
                $pos++
                $closed = $false
                while (-not $closed) {
                    if ($pos -ge $len) { throw 'unterminated quoted field' }
                    $c = $text[$pos]
                    if ($c -eq '"') {
                        if (($pos + 1) -lt $len -and $text[$pos + 1] -eq '"') {
                            [void]$sb.Append('"')
                            $pos += 2
                        }
                        else {
                            $pos++
                            $closed = $true
                        }
                    }
                    else {
                        [void]$sb.Append($c)
                        $pos++
                    }
                }
            }
            else {
                while ($pos -lt $len) {
                    $c = $text[$pos]
                    if ($c -eq "`t" -or $c -eq "`n") { break }
                    if ($c -eq "`r" -and ($pos + 1) -lt $len -and $text[$pos + 1] -eq "`n") { break }
                    if ($c -eq '"') { throw 'quote inside unquoted field' }
                    [void]$sb.Append($c)
                    $pos++
                }
            }
            [void]$fields.Add([pscustomobject]@{ V = $sb.ToString(); Q = $quoted; S = $fStart; E = $pos })

            if ($pos -ge $len) { $rowDone = $true }
            elseif ($text[$pos] -eq "`t") { $pos++ }
            elseif ($text[$pos] -eq "`n") { $pos++; $rowDone = $true }
            elseif ($text[$pos] -eq "`r" -and ($pos + 1) -lt $len -and $text[$pos + 1] -eq "`n") { $pos += 2; $rowDone = $true }
            else { throw 'malformed data after quoted field' }
        }
        [void]$rows.Add($fields)
    }

    if ($rows.Count -lt 1) { throw 'missing header' }
    $header = $rows[0]
    $width = $header.Count
    $names = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $idIdx = -1
    $stIdx = -1
    for ($j = 0; $j -lt $width; $j++) {
        $name = $header[$j].V
        if ($name.Length -eq 0) { throw 'empty header name' }
        if (-not $names.Add($name)) { throw 'duplicate header name' }
        if ($name -ceq 'id') { $idIdx = $j }
        if ($name -ceq 'state') { $stIdx = $j }
    }
    if ($idIdx -lt 0 -or $stIdx -lt 0) { throw 'header lacks id or state' }
    for ($i = 1; $i -lt $rows.Count; $i++) {
        if ($rows[$i].Count -ne $width) { throw "row $($i + 1) has wrong width" }
    }

    # Cross-check the scanner against afdata's parse of the same file.
    $afJson = & afdata query $tsvPath --input-format tsv --no-input-header --raw --to json --max-input-bytes 1073741824
    if ($LASTEXITCODE -ne 0) { throw 'afdata could not parse jobs.tsv' }
    $afRows = ConvertFrom-Json (($afJson) -join "`n")
    if ($afRows.Count -ne $rows.Count) { throw 'afdata row count differs' }
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $afRow = @($afRows[$i])
        if ($afRow.Count -ne $width) { throw 'afdata row width differs' }
        for ($j = 0; $j -lt $width; $j++) {
            if (-not ([string]$afRow[$j] -ceq $rows[$i][$j].V)) { throw 'afdata value differs' }
        }
    }

    # Find the unique data record whose id is exactly the argument.
    $hits = New-Object System.Collections.ArrayList
    for ($i = 1; $i -lt $rows.Count; $i++) {
        if ([string]@($afRows[$i])[$idIdx] -ceq $wantId) { [void]$hits.Add($i) }
    }
    if ($hits.Count -ne 1) { throw "expected exactly one matching record, found $($hits.Count)" }
    $r = [int]$hits[0]
    $stateValue = [string]@($afRows[$r])[$stIdx]
    if ($stateValue -ceq 'done') { exit 0 }

    $field = $rows[$r][$stIdx]
    $replacement = 'done'
    if ($field.Q) { $replacement = '"done"' }
    $newText = $text.Substring(0, $field.S) + $replacement + $text.Substring($field.E)
    $body = $strictUtf8.GetBytes($newText)
    $ms = New-Object System.IO.MemoryStream
    if ($offset -eq 3) { $ms.Write($bytes, 0, 3) }
    $ms.Write($body, 0, $body.Length)
    $outBytes = $ms.ToArray()
    $ms.Dispose()
    [IO.File]::WriteAllBytes($tsvPath, $outBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine("error: $($_.Exception.Message)")
    exit 1
}
