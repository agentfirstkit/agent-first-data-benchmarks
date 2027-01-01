$ErrorActionPreference = 'Continue'

function Fail([string]$message) {
    [Console]::Error.WriteLine('error: ' + $message)
    exit 1
}

function Test-ReparsePoint([string]$path) {
    $item = Get-Item -LiteralPath $path -Force
    return [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

# Positional arguments only: ROOT VERSION
$argList = @($args)
if ($argList.Count -ne 2) { Fail 'usage: solution.ps1 ROOT VERSION' }
$root = [string]$argList[0]
$version = [string]$argList[1]

if ($version -cnotmatch '^[0-9]+(\.[0-9]+)+$') { Fail 'VERSION must be a dotted numeric version' }
if ([string]::IsNullOrEmpty($root)) { Fail 'ROOT is empty' }
if (-not (Test-Path -LiteralPath $root -PathType Container)) { Fail 'ROOT is not a directory' }
if (Test-ReparsePoint $root) { Fail 'ROOT is a link' }
$rootFull = (Get-Item -LiteralPath $root -Force).FullName

$names = @('app.json', 'lib.json')
$paths = @()
$originals = @()
foreach ($name in $names) {
    $p = [IO.Path]::Combine($rootFull, $name)
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { Fail ($name + ' is missing or not a regular file') }
    if (Test-ReparsePoint $p) { Fail ($name + ' is a link') }
    $paths += $p
}

# Validate every input before any change.
foreach ($p in $paths) {
    $type = (& afdata type $p '' --raw 2>$null)
    if ($LASTEXITCODE -ne 0) { Fail ('invalid JSON document: ' + $p) }
    if (([string]$type).Trim() -cne 'object') { Fail ('top level is not an object: ' + $p) }

    $vtype = (& afdata type $p /version --raw 2>$null)
    if ($LASTEXITCODE -ne 0) { Fail ('missing top-level version: ' + $p) }
    if (([string]$vtype).Trim() -cne 'string') { Fail ('top-level version is not a string: ' + $p) }
}

foreach ($p in $paths) {
    $originals += ,([IO.File]::ReadAllBytes($p))
}

function Restore-Originals {
    for ($i = 0; $i -lt $paths.Count; $i++) {
        [IO.File]::WriteAllBytes($paths[$i], $originals[$i])
    }
}

for ($i = 0; $i -lt $paths.Count; $i++) {
    $p = $paths[$i]
    & afdata set $p /version --text $version --require-existing --require-type string 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Restore-Originals
        Fail ('failed to update: ' + $p)
    }
    $now = (& afdata read $p /version --raw --to text 2>$null)
    if ($LASTEXITCODE -ne 0 -or ([string]$now) -cne $version) {
        Restore-Originals
        Fail ('verification failed: ' + $p)
    }
}

exit 0
