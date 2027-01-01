$ErrorActionPreference = 'Continue'

function Stop-Run([string]$message) {
    [Console]::Error.WriteLine('error: ' + $message)
    exit 1
}

function Test-PlainFile([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
    $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
    return (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0)
}

function Test-PlainDir([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Container)) { return $false }
    $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
    return (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0)
}

# Returns $true or $false for a top-level boolean; stops the run otherwise.
function Read-Flag([string]$file, [string]$name) {
    $pointer = '/' + $name
    $typeOut = & afdata type $file $pointer --raw 2>$null
    if ($LASTEXITCODE -ne 0) { Stop-Run ("cannot read " + $pointer + " in " + $file) }
    if ((@($typeOut) -join "`n").Trim() -ne 'boolean') { Stop-Run ($pointer + " is not a boolean") }
    $answer = & afdata bool equals $file $pointer --equals-json true --raw 2>$null
    if ($LASTEXITCODE -ne 0) { Stop-Run ("cannot evaluate " + $pointer) }
    $text = (@($answer) -join "`n").Trim()
    if ($text -eq 'true') { return $true }
    if ($text -eq 'false') { return $false }
    Stop-Run ("unexpected answer for " + $pointer)
}

try {
    $cliArgs = @($args)
    if ($cliArgs.Count -ne 1) { Stop-Run 'usage: solution.ps1 ROOT' }
    $rootArg = [string]$cliArgs[0]
    if ([string]::IsNullOrEmpty($rootArg)) { Stop-Run 'ROOT is empty' }
    if (-not (Test-PlainDir $rootArg)) { Stop-Run 'ROOT is not a regular directory' }
    $root = (Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop).FullName

    # Stage 1: decide publication (no writes happen here).
    $releaseFile = [IO.Path]::Combine($root, 'release.json')
    if (-not (Test-PlainFile $releaseFile)) { Stop-Run 'release.json missing' }
    if (-not (Read-Flag $releaseFile 'publish')) { exit 0 }

    $approvalFile = [IO.Path]::Combine($root, 'approval.json')
    if (-not (Test-PlainFile $approvalFile)) { Stop-Run 'approval.json missing' }
    if (-not (Read-Flag $approvalFile 'signed')) { Stop-Run 'approval not signed' }

    # Stage 2: validate every source and target before the first copy.
    $bundleDir = [IO.Path]::Combine($root, 'bundle')
    $shelfDir = [IO.Path]::Combine($root, 'shelf')
    if (-not (Test-PlainDir $bundleDir)) { Stop-Run 'bundle directory missing' }
    if (-not (Test-PlainDir $shelfDir)) { Stop-Run 'shelf directory missing' }

    $jobs = @()
    foreach ($name in @('cover art.bin', 'index.txt')) {
        $src = [IO.Path]::Combine($bundleDir, $name)
        $dst = [IO.Path]::Combine($shelfDir, $name)
        if (-not (Test-PlainFile $src)) { Stop-Run ("source missing: " + $name) }
        if (Test-Path -LiteralPath $dst) { Stop-Run ("target exists: " + $name) }
        $jobs += [pscustomobject]@{ Src = $src; Dst = $dst; Name = $name }
    }

    # Stage 3: copy, verify, and roll back on any failure.
    $failed = $false
    $failReason = ''
    foreach ($job in $jobs) {
        if ($failed) { break }
        $null = & afdata file copy $job.Src $job.Dst --under $root --verify-content 2>$null
        if ($LASTEXITCODE -ne 0) { $failed = $true; $failReason = 'copy failed: ' + $job.Name; break }
        if (-not (Test-PlainFile $job.Dst)) { $failed = $true; $failReason = 'target missing after copy: ' + $job.Name; break }
        $srcInfo = Get-Item -LiteralPath $job.Src -Force -ErrorAction Stop
        $dstInfo = Get-Item -LiteralPath $job.Dst -Force -ErrorAction Stop
        if ($srcInfo.Length -ne $dstInfo.Length) { $failed = $true; $failReason = 'size mismatch: ' + $job.Name; break }
        $srcHash = (Get-FileHash -LiteralPath $job.Src -Algorithm SHA256 -ErrorAction Stop).Hash
        $dstHash = (Get-FileHash -LiteralPath $job.Dst -Algorithm SHA256 -ErrorAction Stop).Hash
        if ($srcHash -ne $dstHash) { $failed = $true; $failReason = 'byte mismatch: ' + $job.Name; break }
    }

    if ($failed) {
        # Targets were verified absent before copying, so anything present now is ours.
        foreach ($job in $jobs) {
            if (Test-Path -LiteralPath $job.Dst) {
                Remove-Item -LiteralPath $job.Dst -Force -ErrorAction SilentlyContinue
            }
        }
        Stop-Run $failReason
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
