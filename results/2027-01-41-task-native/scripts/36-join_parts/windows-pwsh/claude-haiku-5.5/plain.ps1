Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Fail([string]$message) {
    [Console]::Error.WriteLine("error: $message")
    exit 1
}

# Positional arguments only: no param block, so leading dashes are preserved.
$argv = @($args)
if ($argv.Count -ne 1) {
    Fail 'expected exactly one positional argument: ROOT'
}
$rootArg = [string]$argv[0]
if ([string]::IsNullOrEmpty($rootArg)) {
    Fail 'ROOT is empty'
}

$rootItem = $null
try {
    $rootItem = Get-Item -LiteralPath $rootArg -Force
} catch {
    Fail 'ROOT does not exist'
}
if ($null -eq $rootItem -or -not $rootItem.PSIsContainer) {
    Fail 'ROOT is not a directory'
}
if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    Fail 'ROOT is a link'
}
$rootFull = $rootItem.FullName

function Get-RegularInput([string]$name) {
    $path = [System.IO.Path]::Combine($rootFull, $name)
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($null -eq $item) { Fail "missing input $name" }
    if ($item.PSIsContainer) { Fail "input $name is a directory" }
    if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Fail "input $name is a link" }
    return $path
}

$firstPath = Get-RegularInput 'first.bin'
$secondPath = Get-RegularInput 'second.bin'

$destPath = [System.IO.Path]::Combine($rootFull, 'bundle.bin')
$existing = Get-Item -LiteralPath $destPath -Force -ErrorAction SilentlyContinue
if ($null -ne $existing) {
    Fail 'bundle.bin already exists'
}

# Read both inputs fully before touching the destination.
$bytes1 = [byte[]][System.IO.File]::ReadAllBytes($firstPath)
$bytes2 = [byte[]][System.IO.File]::ReadAllBytes($secondPath)

$stream = $null
$created = $false
try {
    $stream = New-Object System.IO.FileStream($destPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    $created = $true
    if ($bytes1.Length -gt 0) { $stream.Write($bytes1, 0, $bytes1.Length) }
    if ($bytes2.Length -gt 0) { $stream.Write($bytes2, 0, $bytes2.Length) }
    $stream.Flush()
    $stream.Close()
    $stream = $null
} catch {
    if ($null -ne $stream) {
        try { $stream.Dispose() } catch { }
        $stream = $null
    }
    if ($created) {
        try { [System.IO.File]::Delete($destPath) } catch { }
    }
    Fail 'failed to write bundle.bin'
}

exit 0
