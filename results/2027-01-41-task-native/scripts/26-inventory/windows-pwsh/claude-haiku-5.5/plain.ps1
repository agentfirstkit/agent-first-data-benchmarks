$ErrorActionPreference = 'Stop'

function Fail([string]$msg) {
    [Console]::Error.WriteLine("error: $msg")
    exit 1
}

function Get-JsonString([string]$s) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $s.ToCharArray()) {
        $code = [int]$ch
        if ($ch -eq '"') { [void]$sb.Append('\"') }
        elseif ($ch -eq '\') { [void]$sb.Append('\\') }
        elseif ($code -lt 0x20) {
            switch ($code) {
                8  { [void]$sb.Append('\b') }
                9  { [void]$sb.Append('\t') }
                10 { [void]$sb.Append('\n') }
                12 { [void]$sb.Append('\f') }
                13 { [void]$sb.Append('\r') }
                default { [void]$sb.Append(('\u{0:x4}' -f $code)) }
            }
        }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

try {
    $argv = @($args)
    if ($argv.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
    $root = [string]$argv[0]
    if ($root.Length -eq 0) { Fail 'ROOT is empty' }

    $base = (Get-Location).ProviderPath
    $rootFull = [IO.Path]::GetFullPath([IO.Path]::Combine($base, $root))
    if (-not [IO.Directory]::Exists($rootFull)) { Fail 'ROOT is not a directory' }
    $rootItem = Get-Item -LiteralPath $rootFull -Force
    if ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail 'ROOT is a link' }

    $dataPath = [IO.Path]::Combine($rootFull, 'data')
    if (-not [IO.Directory]::Exists($dataPath)) { Fail 'data/ is missing or not a directory' }
    $dataItem = Get-Item -LiteralPath $dataPath -Force
    if (-not $dataItem.PSIsContainer) { Fail 'data is not a directory' }
    if ($dataItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail 'data/ is a link' }

    $outPath = [IO.Path]::Combine($rootFull, 'inventory.json')
    if ([IO.Directory]::Exists($outPath)) { Fail 'inventory.json is a directory' }

    $dataFull = $dataItem.FullName.TrimEnd('\')
    $prefixLen = $dataFull.Length + 1

    $found = New-Object System.Collections.Generic.List[string]
    $entries = @(Get-ChildItem -LiteralPath $dataFull -Recurse -Force -ErrorAction Stop)
    foreach ($e in $entries) {
        if ($e.PSIsContainer) { continue }
        if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if (-not $e.Name.EndsWith('.txt', [StringComparison]::Ordinal)) { continue }
        $rel = $e.FullName.Substring($prefixLen).Replace('\', '/')
        $found.Add($rel)
    }
    $arr = $found.ToArray()
    [Array]::Sort($arr, [StringComparer]::Ordinal)

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('[')
    for ($i = 0; $i -lt $arr.Length; $i++) {
        if ($i -gt 0) { [void]$sb.Append(',') }
        [void]$sb.Append((Get-JsonString $arr[$i]))
    }
    [void]$sb.Append(']')
    [void]$sb.Append("`n")
    $json = $sb.ToString()

    $tmp = [IO.Path]::Combine($rootFull, '.inventory.' + [guid]::NewGuid().ToString('N') + '.tmp')
    $enc = New-Object System.Text.UTF8Encoding($false)
    try {
        [IO.File]::WriteAllText($tmp, $json, $enc)
        Move-Item -LiteralPath $tmp -Destination $outPath -Force -ErrorAction Stop
    }
    finally {
        if ([IO.File]::Exists($tmp)) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
}
catch {
    Fail $_.Exception.Message
}
exit 0
