# Build inventory.json for ROOT\data using afdata.
$ErrorActionPreference = 'Continue'

if ($args.Count -ne 1) {
    [Console]::Error.WriteLine('Expected exactly one positional argument: ROOT')
    exit 2
}

$rootArg = [string]$args[0]
if ($rootArg.Length -eq 0) {
    [Console]::Error.WriteLine('ROOT must not be empty')
    exit 2
}

try {
    $rootItem = Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop
} catch {
    [Console]::Error.WriteLine('ROOT does not exist or is inaccessible')
    exit 2
}

if (-not ($rootItem -is [System.IO.DirectoryInfo])) {
    [Console]::Error.WriteLine('ROOT is not a directory')
    exit 2
}

$rootPath = $rootItem.FullName
$dataPath = [System.IO.Path]::Combine($rootPath, 'data')

try {
    $dataItem = Get-Item -LiteralPath $dataPath -Force -ErrorAction Stop
} catch {
    [Console]::Error.WriteLine('data/ does not exist or is inaccessible')
    exit 2
}

if (-not ($dataItem -is [System.IO.DirectoryInfo])) {
    [Console]::Error.WriteLine('data/ is not a directory')
    exit 2
}

$inventoryPath = [System.IO.Path]::Combine($rootPath, 'inventory.json')

$null = & afdata file list $dataPath --recursive --suffix '.txt' --relative --output-file $inventoryPath --replace
$afdataStatus = $LASTEXITCODE
if ($afdataStatus -ne 0) {
    exit $afdataStatus
}

exit 0
