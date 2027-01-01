$ErrorActionPreference = 'Stop'

function Fail([string]$Message) {
    [Console]::Error.WriteLine("error: $Message")
    exit 1
}

function Test-Link($Item) {
    return (($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Test-AnyEntry([string]$Path) {
    if (Test-Path -LiteralPath $Path) { return $true }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    return ($null -ne $item)
}

# Positional arguments only; no param block.
$argList = @($args)
if ($argList.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
$rootArg = [string]$argList[0]
if ([string]::IsNullOrEmpty($rootArg)) { Fail 'ROOT is empty' }

try {
    $baseDir = (Get-Location).ProviderPath
    $root = [IO.Path]::GetFullPath([IO.Path]::Combine($baseDir, $rootArg))
} catch {
    Fail 'invalid ROOT path'
}

# ROOT must be an existing real directory.
$rootItem = Get-Item -LiteralPath $root -Force -ErrorAction SilentlyContinue
if ($null -eq $rootItem -or -not $rootItem.PSIsContainer) { Fail 'ROOT is not a directory' }
if (Test-Link $rootItem) { Fail 'ROOT is a link' }

$inputPath = [IO.Path]::Combine($root, 'input.bin')
$previewPath = [IO.Path]::Combine($root, 'preview.bin')

# Validate input: must be an existing regular file, not a link.
$inputItem = Get-Item -LiteralPath $inputPath -Force -ErrorAction SilentlyContinue
if ($null -eq $inputItem) { Fail 'input.bin is missing' }
if ($inputItem.PSIsContainer) { Fail 'input.bin is a directory' }
if (Test-Link $inputItem) { Fail 'input.bin is a link' }

# Refuse any existing destination (including dangling links).
if (Test-AnyEntry $previewPath) { Fail 'preview.bin already exists' }

# Use afdata to check both paths are acceptable targets under ROOT.
$guardIn = & afdata file guard $inputPath --under $root
if ($LASTEXITCODE -ne 0) { Fail 'afdata rejected input.bin path' }
$guardOut = & afdata file guard $previewPath --under $root
if ($LASTEXITCODE -ne 0) { Fail 'afdata rejected preview.bin path' }

# Read the input bytes and keep the first 17 (or all if shorter).
try {
    $data = [IO.File]::ReadAllBytes($inputPath)
} catch {
    Fail 'cannot read input.bin'
}
$take = [Math]::Min(17, $data.Length)
$out = New-Object byte[] $take
if ($take -gt 0) { [Array]::Copy($data, 0, $out, 0, $take) }

# Create the destination exclusively; never overwrite.
$fs = $null
$created = $false
try {
    $fs = New-Object IO.FileStream($previewPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    $created = $true
    if ($take -gt 0) { $fs.Write($out, 0, $take) }
    $fs.Flush()
    $fs.Close()
    $fs = $null
} catch {
    if ($null -ne $fs) { $fs.Dispose() }
    if ($created -and (Test-Path -LiteralPath $previewPath)) {
        Remove-Item -LiteralPath $previewPath -Force -ErrorAction SilentlyContinue
    }
    Fail 'cannot write preview.bin'
}

exit 0
