$ErrorActionPreference = 'Stop'

function Stop-Run([string]$message) {
    [Console]::Error.WriteLine("error: $message")
    exit 1
}

function Test-ReparsePoint($item) {
    return [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

function Get-ExistingDirectory([string]$path, [string]$label) {
    if (-not (Test-Path -LiteralPath $path)) { Stop-Run "$label directory is missing" }
    $item = Get-Item -LiteralPath $path -Force
    if (-not ($item -is [IO.DirectoryInfo])) { Stop-Run "$label is not a directory" }
    if (Test-ReparsePoint $item) { Stop-Run "$label is a link" }
    return $item
}

function Remove-OwnedFile([string]$path) {
    if (Test-Path -LiteralPath $path) {
        Remove-Item -LiteralPath $path -Force
    }
}

function Invoke-Main {
    $argv = @($args)
    if ($argv.Count -ne 1) { Stop-Run "expected exactly one argument: ROOT" }
    $rootArg = [string]$argv[0]
    if ([string]::IsNullOrEmpty($rootArg)) { Stop-Run "ROOT is empty" }

    $rootItem = Get-ExistingDirectory $rootArg "ROOT"
    $root = $rootItem.FullName

    $buildPath = [IO.Path]::Combine($root, 'build')
    $stagePath = [IO.Path]::Combine($root, 'stage')
    $buildItem = Get-ExistingDirectory $buildPath "build"
    $stageItem = Get-ExistingDirectory $stagePath "stage"
    $buildPath = $buildItem.FullName
    $stagePath = $stageItem.FullName

    # Scan build/ recursively, including hidden entries, for regular .zip files.
    $files = @(Get-ChildItem -LiteralPath $buildPath -Recurse -Force -File -ErrorAction Stop)
    $zips = @($files | Where-Object { $_.Name.EndsWith('.zip', [StringComparison]::Ordinal) })
    if ($zips.Count -ne 2) { Stop-Run "expected exactly 2 .zip files under build, found $($zips.Count)" }

    $names = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($zip in $zips) {
        if (Test-ReparsePoint $zip) { Stop-Run "source is a link: $($zip.Name)" }
        if (-not $zip.PSIsContainer -and $zip.Attributes -band [IO.FileAttributes]::Directory) {
            Stop-Run "source is not a regular file: $($zip.Name)"
        }
        if (-not $names.Add($zip.Name)) { Stop-Run "duplicate basename: $($zip.Name)" }
    }

    # Validate destinations before any write.
    $pairs = @()
    foreach ($zip in $zips) {
        $dst = [IO.Path]::Combine($stagePath, $zip.Name)
        if (Test-Path -LiteralPath $dst) { Stop-Run "destination already exists: $($zip.Name)" }
        $pairs += ,@($zip.FullName, $dst)
    }

    $copied = @()
    foreach ($pair in $pairs) {
        $src = [string]$pair[0]
        $dst = [string]$pair[1]
        & afdata file copy $src $dst --under $root --verify-content | Out-Null
        $code = $LASTEXITCODE
        if ($code -ne 0) {
            # Roll back everything this run created.
            Remove-OwnedFile $dst
            foreach ($done in $copied) { Remove-OwnedFile $done }
            Stop-Run "afdata file copy failed for $(Split-Path -Leaf $src) with exit $code"
        }
        $copied += $dst
    }

    Write-Output "copied $($copied.Count) files to stage"
    exit 0
}

try {
    Invoke-Main @args
} catch {
    [Console]::Error.WriteLine("error: $($_.Exception.Message)")
    exit 1
}
