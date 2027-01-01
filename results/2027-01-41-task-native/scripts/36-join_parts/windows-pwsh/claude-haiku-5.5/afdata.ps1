$ErrorActionPreference = 'Stop'

# Usage: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1 ROOT
# Creates ROOT\bundle.bin = bytes of ROOT\first.bin followed by bytes of ROOT\second.bin.

function Stop-Run {
    param([string]$Message, [int]$Code)
    [Console]::Error.WriteLine($Message)
    exit $Code
}

# afdata guard: returns $true when afdata accepts PATH as strictly inside ROOT (no links, no ..).
function Test-AfdataGuard {
    param([string]$PathArg, [string]$RootArg)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $null = & afdata file guard $PathArg --under $RootArg 2>&1
        $rc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $prev
    }
    return ($rc -eq 0)
}

# Returns $true when PATH exists as any entry (including dangling links).
function Test-EntryExists {
    param([string]$PathArg)
    if ([IO.File]::Exists($PathArg) -or [IO.Directory]::Exists($PathArg)) { return $true }
    $item = Get-Item -LiteralPath $PathArg -Force -ErrorAction SilentlyContinue
    return ($null -ne $item)
}

# Returns $true when PATH is an ordinary regular file (not a directory, not a link).
function Test-RegularFile {
    param([string]$PathArg)
    $item = Get-Item -LiteralPath $PathArg -Force -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $false }
    if ($item.PSIsContainer) { return $false }
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
    return $true
}

$argList = @($args)
if ($argList.Count -ne 1) { Stop-Run 'usage: solution.ps1 ROOT' 2 }
$rootText = [string]$argList[0]
if ([string]::IsNullOrEmpty($rootText)) { Stop-Run 'ROOT is empty' 2 }

$cwd = (Get-Location).ProviderPath
$rootFull = [IO.Path]::GetFullPath([IO.Path]::Combine($cwd, $rootText))

$rootItem = Get-Item -LiteralPath $rootFull -Force -ErrorAction SilentlyContinue
if ($null -eq $rootItem -or -not $rootItem.PSIsContainer) { Stop-Run "ROOT is not a directory: $rootFull" 1 }
if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Stop-Run "ROOT is a link: $rootFull" 1 }

$firstPath = [IO.Path]::Combine($rootFull, 'first.bin')
$secondPath = [IO.Path]::Combine($rootFull, 'second.bin')
$bundlePath = [IO.Path]::Combine($rootFull, 'bundle.bin')

# Validate every input and the destination before changing anything.
foreach ($p in @($firstPath, $secondPath)) {
    if (-not (Test-RegularFile $p)) { Stop-Run "input is not a regular file: $p" 1 }
    if (-not (Test-AfdataGuard $p $rootFull)) { Stop-Run "afdata guard refused input: $p" 1 }
}

if (Test-EntryExists $bundlePath) { Stop-Run "destination already exists: $bundlePath" 1 }
if (-not (Test-AfdataGuard $bundlePath $rootFull)) { Stop-Run "afdata guard refused destination: $bundlePath" 1 }

$expected = (Get-Item -LiteralPath $firstPath -Force).Length + (Get-Item -LiteralPath $secondPath -Force).Length

# Byte-exact concatenation. CreateNew refuses a destination created in the meantime.
$created = $false
try {
    $dst = New-Object IO.FileStream($bundlePath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    $created = $true
    try {
        foreach ($src in @($firstPath, $secondPath)) {
            $in = New-Object IO.FileStream($src, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            try {
                $in.CopyTo($dst)
            }
            finally {
                $in.Dispose()
            }
        }
    }
    finally {
        $dst.Dispose()
    }
    $actual = (Get-Item -LiteralPath $bundlePath -Force).Length
    if ($actual -ne $expected) { throw "size mismatch: expected $expected, wrote $actual" }
}
catch {
    if ($created -and (Test-Path -LiteralPath $bundlePath)) {
        Remove-Item -LiteralPath $bundlePath -Force -ErrorAction SilentlyContinue
    }
    Stop-Run "failed to write bundle.bin: $($_.Exception.Message)" 1
}

exit 0
