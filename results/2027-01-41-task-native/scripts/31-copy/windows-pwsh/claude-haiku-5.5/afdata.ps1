$ErrorActionPreference = 'Stop'

function Fail([string]$msg) {
    [Console]::Error.WriteLine("error: $msg")
    exit 1
}

# Returns an existing non-link item of the requested kind, or fails.
function Get-PlainItem([string]$p, [bool]$wantDir) {
    if (-not (Test-Path -LiteralPath $p)) { Fail "missing: $p" }
    $item = Get-Item -LiteralPath $p -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail "link not allowed: $p" }
    if ($wantDir) {
        if (-not $item.PSIsContainer) { Fail "not a directory: $p" }
    } else {
        if ($item.PSIsContainer) { Fail "not a regular file: $p" }
    }
    return $item
}

$argv = @($args)
if ($argv.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
$rootArg = [string]$argv[0]
if ($rootArg.Length -eq 0) { Fail 'ROOT is empty' }

$rootItem = Get-PlainItem $rootArg $true
$root = $rootItem.FullName
$srcDir = [IO.Path]::Combine($root, 'src')
$outDir = [IO.Path]::Combine($root, 'out')
$listPath = [IO.Path]::Combine($root, 'list.txt')
$null = Get-PlainItem $srcDir $true
$null = Get-PlainItem $outDir $true
$null = Get-PlainItem $listPath $false

# Read list.txt through afdata (UTF-8 lines, LF/CRLF/unterminated last line).
$listJson = & afdata text lines $listPath
if ($LASTEXITCODE -ne 0) { Fail 'cannot read list.txt' }
$listEvent = ($listJson -join "`n") | ConvertFrom-Json
$rawNames = @($listEvent.result.value)

$names = New-Object System.Collections.ArrayList
$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($n in $rawNames) {
    $name = [string]$n
    if ($name.Length -eq 0) { continue }
    if ($name -eq '.' -or $name -eq '..') { Fail "reserved name: $name" }
    if ($name.IndexOfAny([char[]]@('/', '\', ':', '*', '?', '"', '<', '>', '|')) -ge 0) {
        Fail "invalid leaf name: $name"
    }
    foreach ($ch in $name.ToCharArray()) {
        if ([int]$ch -lt 32) { Fail "control character in name: $name" }
    }
    if (-not $seen.Add($name)) { Fail "repeated name: $name" }
    [void]$names.Add($name)
}

# Validate every input and target before any change.
$pairs = New-Object System.Collections.ArrayList
foreach ($name in $names) {
    $srcPath = [IO.Path]::Combine($srcDir, $name)
    $dstPath = [IO.Path]::Combine($outDir, $name)
    $null = Get-PlainItem $srcPath $false
    if (Test-Path -LiteralPath $dstPath) { Fail "target exists: $dstPath" }
    [void]$pairs.Add(@($srcPath, $dstPath))
}

# Copy with afdata; roll back our own copies on any failure.
$copied = New-Object System.Collections.ArrayList
foreach ($pair in $pairs) {
    $srcPath = [string]$pair[0]
    $dstPath = [string]$pair[1]
    $null = & afdata file copy $srcPath $dstPath --under $root --verify-content
    if ($LASTEXITCODE -ne 0) {
        foreach ($c in $copied) {
            Remove-Item -LiteralPath $c -Force -ErrorAction SilentlyContinue
        }
        Fail "copy failed: $srcPath"
    }
    [void]$copied.Add($dstPath)
}

exit 0
