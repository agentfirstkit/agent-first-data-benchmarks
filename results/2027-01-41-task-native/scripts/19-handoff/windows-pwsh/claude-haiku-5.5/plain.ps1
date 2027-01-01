trap { [Console]::Error.WriteLine('error: ' + $_.Exception.Message); exit 1 }
$ErrorActionPreference = 'Stop'

function Fail([string]$msg) {
    [Console]::Error.WriteLine('error: ' + $msg)
    exit 1
}

# Returns 'none', 'link', 'dir' or 'file' for a literal path.
function Get-Kind([string]$p) {
    if (-not (Test-Path -LiteralPath $p)) { return 'none' }
    $a = [IO.File]::GetAttributes($p)
    if (($a -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return 'link' }
    if (($a -band [IO.FileAttributes]::Directory) -ne 0) { return 'dir' }
    return 'file'
}

# Reads a file as strict UTF-8 and parses it as a JSON object.
function Read-JsonObject([string]$p) {
    $bytes = [IO.File]::ReadAllBytes($p)
    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    $txt = $enc.GetString($bytes)
    $obj = ConvertFrom-Json -InputObject $txt
    if ($obj -isnot [System.Management.Automation.PSCustomObject]) {
        Fail ('not a JSON object: ' + $p)
    }
    return ,$obj
}

# Exact (case-sensitive, decoded) member lookup. Returns the property or $null.
function Get-Member1($obj, [string]$name) {
    $found = @()
    foreach ($pr in $obj.PSObject.Properties) {
        if ($pr.Name -ceq $name) { $found += ,$pr }
    }
    if ($found.Count -ne 1) { return $null }
    return $found[0]
}

if ($args.Count -lt 1) { Fail 'usage: solution.ps1 ROOT' }
$rootArg = [string]$args[0]
$root = [IO.Path]::GetFullPath([IO.Path]::Combine([Environment]::CurrentDirectory, $rootArg))
if ((Get-Kind $root) -ne 'dir') { Fail 'ROOT is not a directory' }

# request.json
$reqPath = [IO.Path]::Combine($root, 'request.json')
if ((Get-Kind $reqPath) -ne 'file') { Fail 'request.json missing' }
$req = Read-JsonObject $reqPath
$sendP = Get-Member1 $req 'send'
if ($null -eq $sendP -or -not ($sendP.Value -is [bool])) { Fail 'send must be boolean' }
if (-not $sendP.Value) { exit 0 }

$laneP = Get-Member1 $req 'lane'
if ($null -eq $laneP -or -not ($laneP.Value -is [string])) { Fail 'lane must be string' }
$lane = [string]$laneP.Value
if (-not (($lane -ceq 'fast') -or ($lane -ceq 'slow'))) { Fail 'lane must be fast or slow' }

# approval.json (fast only)
if ($lane -ceq 'fast') {
    $apPath = [IO.Path]::Combine($root, 'approval.json')
    if ((Get-Kind $apPath) -ne 'file') { Fail 'approval.json missing' }
    $appr = Read-JsonObject $apPath
    $approvedP = Get-Member1 $appr 'approved'
    if ($null -eq $approvedP -or -not ($approvedP.Value -is [bool]) -or (-not $approvedP.Value)) {
        Fail 'approval not granted'
    }
}

# selected directory
$selDir = [IO.Path]::Combine($root, $lane)
if ((Get-Kind $selDir) -ne 'dir') { Fail 'lane directory missing' }
$infoPath = [IO.Path]::Combine($selDir, 'info.json')
if ((Get-Kind $infoPath) -ne 'file') { Fail 'info.json missing' }
$info = Read-JsonObject $infoPath
$readyP = Get-Member1 $info 'ready'
if ($null -eq $readyP -or -not ($readyP.Value -is [bool]) -or (-not $readyP.Value)) {
    Fail 'not ready'
}

# out directory and payload preflight
$outDir = [IO.Path]::Combine($root, 'out')
if ((Get-Kind $outDir) -ne 'dir') { Fail 'out directory missing' }

$names = @('payload.bin', 'receipt.txt')
foreach ($name in $names) {
    $src = [IO.Path]::Combine($selDir, $name)
    if ((Get-Kind $src) -ne 'file') { Fail ('source not a regular file: ' + $name) }
    $dst = [IO.Path]::Combine($outDir, $name)
    if ((Get-Kind $dst) -ne 'none') { Fail ('destination exists: ' + $name) }
}

# copy
$copied = @()
try {
    foreach ($name in $names) {
        $src = [IO.Path]::Combine($selDir, $name)
        $dst = [IO.Path]::Combine($outDir, $name)
        [IO.File]::Copy($src, $dst, $false)
        $copied += $dst
    }
} catch {
    foreach ($c in $copied) { [IO.File]::Delete($c) }
    throw
}
exit 0
