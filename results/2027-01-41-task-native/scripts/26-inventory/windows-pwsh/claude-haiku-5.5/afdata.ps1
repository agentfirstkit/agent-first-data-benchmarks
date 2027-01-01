$ErrorActionPreference = 'Stop'

function Fail([string]$message, [int]$code) {
    [Console]::Error.WriteLine("error: " + $message)
    exit $code
}

# Positional arguments only: ROOT is the first argument.
$argList = @($args)
if ($argList.Count -lt 1) { Fail 'usage: solution.ps1 ROOT' 2 }
$rootArg = [string]$argList[0]
if ([string]::IsNullOrEmpty($rootArg)) { Fail 'ROOT is empty' 2 }

# Validate ROOT (literal path, must be a non-link directory).
if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Fail 'ROOT is missing or not a directory' 3 }
$rootItem = Get-Item -LiteralPath $rootArg -Force
if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'ROOT is a link' 3 }
$root = $rootItem.FullName

# Validate data/ (literal path, must be a non-link directory).
$dataPath = [System.IO.Path]::Combine($root, 'data')
if (-not (Test-Path -LiteralPath $dataPath)) { Fail 'data/ is missing' 4 }
if (-not (Test-Path -LiteralPath $dataPath -PathType Container)) { Fail 'data/ is not a directory' 4 }
$dataItem = Get-Item -LiteralPath $dataPath -Force
if (($dataItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'data/ is a link' 4 }
$data = $dataItem.FullName

# Reject any link inside data/ (including hidden entries).
$allEntries = @(Get-ChildItem -LiteralPath $data -Recurse -Force)
foreach ($entry in $allEntries) {
    if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Fail 'data/ contains a link' 5
    }
}

$outPath = [System.IO.Path]::Combine($root, 'inventory.json')

# Build inventory with afdata: regular files only, recursive, relative with / separators,
# literal case-sensitive suffix, hidden names included, sorted, JSON output published atomically.
& afdata file list $data --recursive --relative --suffix '.txt' --to json --output-file $outPath --replace --under $root | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'afdata failed' 1 }

exit 0
