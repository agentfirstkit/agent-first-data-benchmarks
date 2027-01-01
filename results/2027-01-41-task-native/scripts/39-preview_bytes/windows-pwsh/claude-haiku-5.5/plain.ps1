$ErrorActionPreference = 'Stop'

function Stop-Run([string]$message) {
    [Console]::Error.WriteLine("error: $message")
    exit 1
}

function Get-EntryOrNull([string]$literal) {
    return Get-Item -LiteralPath $literal -Force -ErrorAction SilentlyContinue
}

$argv = @($args)
if ($argv.Count -ne 1) { Stop-Run 'usage: solution.ps1 ROOT' }
$rootArg = [string]$argv[0]
if ([string]::IsNullOrEmpty($rootArg)) { Stop-Run 'ROOT is empty' }

try {
    $base = (Get-Location).ProviderPath
    $rootFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($base, $rootArg))

    # ROOT must be a real directory (not a link)
    $rootItem = Get-EntryOrNull $rootFull
    if ($null -eq $rootItem) { Stop-Run 'ROOT does not exist' }
    if (-not $rootItem.PSIsContainer) { Stop-Run 'ROOT is not a directory' }
    if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Stop-Run 'ROOT is a link' }

    $inPath = [System.IO.Path]::Combine($rootFull, 'input.bin')
    $outPath = [System.IO.Path]::Combine($rootFull, 'preview.bin')

    # Input must be a regular file, not a link
    $inItem = Get-EntryOrNull $inPath
    if ($null -eq $inItem) { Stop-Run 'input.bin is missing' }
    if ($inItem.PSIsContainer) { Stop-Run 'input.bin is a directory' }
    if (($inItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Stop-Run 'input.bin is a link' }

    # Destination must not exist (including dangling links)
    $outItem = Get-EntryOrNull $outPath
    if ($null -ne $outItem) { Stop-Run 'preview.bin already exists' }

    # Read at most the first 17 bytes
    $want = 17
    $buf = New-Object byte[] $want
    $got = 0
    $inStream = New-Object System.IO.FileStream($inPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        while ($got -lt $want) {
            $chunk = $inStream.Read($buf, $got, $want - $got)
            if ($chunk -le 0) { break }
            $got += $chunk
        }
    }
    finally {
        $inStream.Dispose()
    }

    $data = New-Object byte[] $got
    if ($got -gt 0) { [System.Array]::Copy($buf, $data, $got) }

    # Create destination exclusively; remove it again if writing fails
    $created = $false
    try {
        $outStream = New-Object System.IO.FileStream($outPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $created = $true
        try {
            if ($got -gt 0) { $outStream.Write($data, 0, $got) }
            $outStream.Flush()
        }
        finally {
            $outStream.Dispose()
        }
    }
    catch {
        if ($created -and (Test-Path -LiteralPath $outPath)) {
            Remove-Item -LiteralPath $outPath -Force -ErrorAction SilentlyContinue
        }
        Stop-Run 'failed to write preview.bin'
    }
}
catch {
    Stop-Run 'unexpected failure'
}

exit 0
