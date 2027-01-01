$ErrorActionPreference = 'Continue'

function Exit-Fail([string]$Message) {
    [Console]::Error.WriteLine("error: $Message")
    exit 1
}

function Invoke-Af([string[]]$Cmd) {
    $o = & afdata @Cmd 2>$null
    $c = $LASTEXITCODE
    return [pscustomobject]@{ Code = $c; Out = (@($o) -join "`n") }
}

function Test-RegularFile([string]$P) {
    $i = Get-Item -LiteralPath $P -Force -ErrorAction SilentlyContinue
    if ($null -eq $i) { return $false }
    if ($i.PSIsContainer) { return $false }
    if ($i.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return $false }
    return $true
}

function Test-PlainDir([string]$P) {
    $i = Get-Item -LiteralPath $P -Force -ErrorAction SilentlyContinue
    if ($null -eq $i) { return $false }
    if (-not $i.PSIsContainer) { return $false }
    if ($i.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return $false }
    return $true
}

# Returns a regular, valid JSON object file or fails.
function Assert-JsonObjectFile([string]$P) {
    if (-not (Test-RegularFile $P)) { Exit-Fail "not a regular file: $P" }
    $r = Invoke-Af @('type', $P, '--raw')
    if ($r.Code -ne 0 -or $r.Out.Trim() -ne 'object') { Exit-Fail "not a valid JSON object: $P" }
}

# Returns $true / $false for a boolean-at-path test; fails on error or wrong type.
function Get-BoolAt([string]$P, [string]$Path, [string]$Json) {
    $r = Invoke-Af @('bool', 'equals', $P, $Path, '--equals-json', $Json, '--raw')
    if ($r.Code -ne 0) { Exit-Fail "check failed for $P at $Path" }
    $v = $r.Out.Trim()
    if ($v -eq 'true') { return $true }
    if ($v -eq 'false') { return $false }
    Exit-Fail "unexpected answer for $P at $Path"
}

if ($args.Count -lt 1) { Exit-Fail 'usage: solution.ps1 ROOT' }
$rootArg = [string]$args[0]

try {
    $rootItem = Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop
} catch {
    Exit-Fail 'ROOT does not exist'
}
if (-not (Test-PlainDir $rootItem.FullName)) { Exit-Fail 'ROOT is not a plain directory' }
$root = $rootItem.FullName

# 1. request.json
$requestPath = [System.IO.Path]::Combine($root, 'request.json')
Assert-JsonObjectFile $requestPath
$send = Get-BoolAt $requestPath '/send' 'true'
if (-not $send) { exit 0 }

# 2. lane
$lane = $null
$r = Invoke-Af @('bool', 'equals', $requestPath, '/lane', '--equals-text', 'fast', '--raw')
if ($r.Code -eq 0 -and $r.Out.Trim() -eq 'true') { $lane = 'fast' }
if ($null -eq $lane) {
    $r = Invoke-Af @('bool', 'equals', $requestPath, '/lane', '--equals-text', 'slow', '--raw')
    if ($r.Code -eq 0 -and $r.Out.Trim() -eq 'true') { $lane = 'slow' }
}
if ($null -eq $lane) { Exit-Fail 'lane must be exactly "fast" or "slow"' }

# 3. approval for fast only
if ($lane -eq 'fast') {
    $approvalPath = [System.IO.Path]::Combine($root, 'approval.json')
    Assert-JsonObjectFile $approvalPath
    if (-not (Get-BoolAt $approvalPath '/approved' 'true')) { Exit-Fail 'fast request not approved' }
}

# 4. lane directory and info.json
$laneDir = [System.IO.Path]::Combine($root, $lane)
if (-not (Test-PlainDir $laneDir)) { Exit-Fail "missing lane directory: $lane" }
$infoPath = [System.IO.Path]::Combine($laneDir, 'info.json')
Assert-JsonObjectFile $infoPath
if (-not (Get-BoolAt $infoPath '/ready' 'true')) { Exit-Fail 'lane not ready' }

# 5. sources
$srcPayload = [System.IO.Path]::Combine($laneDir, 'payload.bin')
$srcReceipt = [System.IO.Path]::Combine($laneDir, 'receipt.txt')
if (-not (Test-RegularFile $srcPayload)) { Exit-Fail 'payload.bin is not a regular file' }
if (-not (Test-RegularFile $srcReceipt)) { Exit-Fail 'receipt.txt is not a regular file' }

# 6. destinations
$outDir = [System.IO.Path]::Combine($root, 'out')
if (-not (Test-PlainDir $outDir)) { Exit-Fail 'out/ directory does not exist' }
$dstPayload = [System.IO.Path]::Combine($outDir, 'payload.bin')
$dstReceipt = [System.IO.Path]::Combine($outDir, 'receipt.txt')
if (Test-Path -LiteralPath $dstPayload) { Exit-Fail 'out/payload.bin already exists' }
if (Test-Path -LiteralPath $dstReceipt) { Exit-Fail 'out/receipt.txt already exists' }

# 7. copy
$c1 = Invoke-Af @('file', 'copy', $srcPayload, $dstPayload, '--verify-content')
if ($c1.Code -ne 0) {
    if (Test-Path -LiteralPath $dstPayload) { Remove-Item -LiteralPath $dstPayload -Force -ErrorAction SilentlyContinue }
    Exit-Fail 'copy of payload.bin failed'
}
$c2 = Invoke-Af @('file', 'copy', $srcReceipt, $dstReceipt, '--verify-content')
if ($c2.Code -ne 0) {
    if (Test-Path -LiteralPath $dstReceipt) { Remove-Item -LiteralPath $dstReceipt -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $dstPayload -Force -ErrorAction SilentlyContinue
    Exit-Fail 'copy of receipt.txt failed'
}
exit 0
