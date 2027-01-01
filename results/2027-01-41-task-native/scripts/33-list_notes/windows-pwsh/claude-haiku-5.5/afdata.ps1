$ErrorActionPreference = 'Stop'

function Fail([string]$message) {
    [Console]::Error.WriteLine("error: $message")
    exit 1
}

function Get-ByteKey([string]$text) {
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($text)
    $sb = New-Object System.Text.StringBuilder
    foreach ($b in $bytes) { [void]$sb.Append($b.ToString('X2')) }
    return $sb.ToString()
}

function Get-JsonString([string]$text) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $text.ToCharArray()) {
        $code = [int]$ch
        if ($ch -eq '"') { [void]$sb.Append('\"') }
        elseif ($ch -eq '\') { [void]$sb.Append('\\') }
        elseif ($code -lt 0x20) { [void]$sb.Append(('\u{0:x4}' -f $code)) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

# Exactly one positional argument: ROOT. Read $args directly (no param block).
$argList = @($args)
if ($argList.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
$rootArg = [string]$argList[0]
if ([string]::IsNullOrEmpty($rootArg)) { Fail 'ROOT is empty' }

# Validate ROOT.
try {
    $rootItem = Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop
} catch {
    Fail 'ROOT does not exist'
}
if (-not $rootItem.PSIsContainer) { Fail 'ROOT is not a directory' }
if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'ROOT is a link' }
$rootFull = $rootItem.FullName

# Validate notes/.
$notesFull = [IO.Path]::Combine($rootFull, 'notes')
try {
    $notesItem = Get-Item -LiteralPath $notesFull -Force -ErrorAction Stop
} catch {
    Fail 'notes is absent'
}
if (-not $notesItem.PSIsContainer) { Fail 'notes is not a directory' }
if (($notesItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'notes is a link' }

# Validate index.json target (if present it must be a plain file).
$indexFull = [IO.Path]::Combine($rootFull, 'index.json')
if ([IO.Directory]::Exists($indexFull)) { Fail 'index.json is a directory' }

# List through afdata (exact case, direct children only, hidden included).
$afdataExe = (Get-Command afdata -CommandType Application -ErrorAction Stop).Source
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $afdataExe
$psi.UseShellExecute = $false
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardInput = $true
$psi.StandardOutputEncoding = [Text.Encoding]::UTF8
$quotedArgs = New-Object System.Collections.Generic.List[string]
foreach ($a in @('file', 'list', $notesFull, '--suffix', '.md', '--relative', '--to', 'json', '--raw')) {
    # Windows argv quoting: wrap in quotes, double backslashes before quotes, escape quotes.
    $q = [regex]::Replace([string]$a, '(\\*)"', '$1$1\"')
    $q = [regex]::Replace($q, '(\\+)$', '$1$1')
    $quotedArgs.Add('"' + $q + '"')
}
$psi.Arguments = [string]::Join(' ', $quotedArgs)
$proc = New-Object System.Diagnostics.Process
$proc.StartInfo = $psi
[void]$proc.Start()
$proc.StandardInput.Close()
$outText = $proc.StandardOutput.ReadToEnd()
$proc.WaitForExit()
$afCode = $proc.ExitCode
$proc.Dispose()
if ($afCode -ne 0) { Fail 'afdata file list failed' }

$parsed = $null
try {
    $parsed = ConvertFrom-Json -InputObject $outText
} catch {
    Fail 'afdata output is not JSON'
}
if ($null -eq $parsed) { Fail 'afdata output is empty' }
if (-not ($parsed -is [System.Array])) { Fail 'afdata output is not an array' }

$names = New-Object System.Collections.Generic.List[string]
$seen = New-Object System.Collections.Generic.HashSet[string]([StringComparer]::Ordinal)
foreach ($item in $parsed) {
    if (-not ($item -is [string])) { Fail 'listed entry is not a string' }
    $name = [string]$item
    if ($name.Length -eq 0) { Fail 'empty name' }
    if (-not $name.EndsWith('.md', [StringComparison]::Ordinal)) { Fail 'name lacks .md suffix' }
    if ($name.IndexOfAny([char[]]@('/', '\')) -ge 0) { Fail 'name contains a separator' }
    if (-not $seen.Add($name)) { Fail 'duplicate name' }
    $full = [IO.Path]::Combine($notesFull, $name)
    if (-not [IO.File]::Exists($full)) { Fail 'listed entry is not a regular file' }
    $names.Add($name)
}

# Sort by UTF-8 bytes: uppercase hex of bytes compares ordinally in byte order.
$keys = New-Object 'string[]' $names.Count
$vals = New-Object 'string[]' $names.Count
for ($i = 0; $i -lt $names.Count; $i++) {
    $keys[$i] = Get-ByteKey $names[$i]
    $vals[$i] = $names[$i]
}
if ($names.Count -gt 1) {
    [Array]::Sort($keys, $vals, [StringComparer]::Ordinal)
}

$sb = New-Object System.Text.StringBuilder
[void]$sb.Append('[')
for ($i = 0; $i -lt $vals.Length; $i++) {
    if ($i -gt 0) { [void]$sb.Append(',') }
    [void]$sb.Append((Get-JsonString $vals[$i]))
}
[void]$sb.Append(']')
[void]$sb.Append("`n")
$bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($sb.ToString())

# Stage in ROOT, then replace atomically; remove the staging file on any failure.
$tmpFull = [IO.Path]::Combine($rootFull, ('index.json.tmp-' + [guid]::NewGuid().ToString('N')))
try {
    [IO.File]::WriteAllBytes($tmpFull, $bytes)
    Move-Item -LiteralPath $tmpFull -Destination $indexFull -Force -ErrorAction Stop
} catch {
    if ([IO.File]::Exists($tmpFull)) { [IO.File]::Delete($tmpFull) }
    Fail 'could not write index.json'
}
exit 0
