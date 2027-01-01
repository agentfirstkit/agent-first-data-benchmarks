$ErrorActionPreference = 'Stop'
$exitCode = 1
$tmpPath = $null
try {
    $argList = @($args)
    if ($argList.Count -ne 1) { throw 'expected exactly one argument: ROOT' }
    $rootText = [string]$argList[0]
    if ([string]::IsNullOrEmpty($rootText)) { throw 'ROOT is empty' }

    $base = (Get-Location).ProviderPath
    $root = [IO.Path]::GetFullPath([IO.Path]::Combine($base, $rootText))

    $rootItem = Get-Item -LiteralPath $root -Force
    if (-not $rootItem.PSIsContainer) { throw 'ROOT is not a directory' }

    $notesPath = [IO.Path]::Combine($root, 'notes')
    $notesItem = Get-Item -LiteralPath $notesPath -Force
    if (-not $notesItem.PSIsContainer) { throw 'notes/ is not a directory' }

    $dest = [IO.Path]::Combine($root, 'index.json')
    if (Test-Path -LiteralPath $dest) {
        $destItem = Get-Item -LiteralPath $dest -Force
        if ($destItem.PSIsContainer) { throw 'index.json is a directory' }
    }

    $found = New-Object System.Collections.ArrayList
    foreach ($entry in @(Get-ChildItem -LiteralPath $notesPath -Force)) {
        if ($entry.PSIsContainer) { continue }
        if (($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
        $entryName = [string]$entry.Name
        if ($entryName.EndsWith('.md', [StringComparison]::Ordinal)) {
            [void]$found.Add($entryName)
        }
    }

    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    $n = $found.Count
    $names = [string[]]$found.ToArray()
    $keys = New-Object 'string[]' $n
    for ($i = 0; $i -lt $n; $i++) {
        $keys[$i] = ([BitConverter]::ToString($enc.GetBytes($names[$i]))).Replace('-', '')
    }
    if ($n -gt 1) {
        [Array]::Sort($keys, $names, [StringComparer]::Ordinal)
    }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('[')
    for ($i = 0; $i -lt $n; $i++) {
        if ($i -gt 0) { [void]$sb.Append(',') }
        [void]$sb.Append('"')
        foreach ($ch in $names[$i].ToCharArray()) {
            $code = [int]$ch
            if ($code -eq 0x22) { [void]$sb.Append('\"') }
            elseif ($code -eq 0x5C) { [void]$sb.Append('\\') }
            elseif ($code -lt 0x20) { [void]$sb.Append(('\u{0:x4}' -f $code)) }
            else { [void]$sb.Append($ch) }
        }
        [void]$sb.Append('"')
    }
    [void]$sb.Append(']')
    $bytes = $enc.GetBytes($sb.ToString())

    $tmpPath = [IO.Path]::Combine($root, '.index.json.' + [Guid]::NewGuid().ToString('N') + '.tmp')
    [IO.File]::WriteAllBytes($tmpPath, $bytes)
    if (Test-Path -LiteralPath $dest) {
        [IO.File]::Replace($tmpPath, $dest, [NullString]::Value)
    } else {
        [IO.File]::Move($tmpPath, $dest)
    }
    $tmpPath = $null
    $exitCode = 0
}
catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    $exitCode = 1
}
finally {
    if ($tmpPath -ne $null -and [IO.File]::Exists($tmpPath)) {
        [IO.File]::Delete($tmpPath)
    }
}
exit $exitCode
