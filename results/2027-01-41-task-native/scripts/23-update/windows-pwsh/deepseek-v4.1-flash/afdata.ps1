$argumentCount = $args.Count
if ($argumentCount -ne 2) {
    [Console]::Error.WriteLine('usage: solution.ps1 ROOT VERSION')
    exit 1
}

$rootArgument = [string]$args[0]
$versionArgument = [string]$args[1]

if ($rootArgument.Length -eq 0) {
    [Console]::Error.WriteLine('ROOT must not be empty')
    exit 1
}

if ($versionArgument -notmatch '\A[0-9]+(?:\.[0-9]+)+\z') {
    [Console]::Error.WriteLine('VERSION must be a dotted version')
    exit 1
}

$rootItem = $null
try {
    $rootItem = Get-Item -LiteralPath $rootArgument -Force -ErrorAction Stop
} catch {
    [Console]::Error.WriteLine('ROOT is missing or unreadable')
    exit 1
}

if (-not $rootItem.PSIsContainer) {
    [Console]::Error.WriteLine('ROOT is not a directory')
    exit 1
}

$rootFullPath = $rootItem.FullName
$appPath = [System.IO.Path]::Combine($rootFullPath, 'app.json')
$libPath = [System.IO.Path]::Combine($rootFullPath, 'lib.json')

if (-not (Test-Path -LiteralPath $appPath -PathType Leaf)) {
    [Console]::Error.WriteLine('app.json is missing or not a regular file')
    exit 1
}
if (-not (Test-Path -LiteralPath $libPath -PathType Leaf)) {
    [Console]::Error.WriteLine('lib.json is missing or not a regular file')
    exit 1
}

$filePaths = @($appPath, $libPath)
foreach ($filePath in $filePaths) {
    $rootType = & afdata type $filePath --raw 2>$null
    $rootTypeExit = $LASTEXITCODE
    if ($rootTypeExit -ne 0) {
        [Console]::Error.WriteLine('JSON file is malformed or unreadable')
        exit 1
    }
    $rootTypeText = [string]$rootType
    if ($rootTypeText -ne 'object') {
        [Console]::Error.WriteLine('JSON file root must be an object')
        exit 1
    }

    $versionType = & afdata type $filePath /version --raw 2>$null
    $versionTypeExit = $LASTEXITCODE
    if ($versionTypeExit -ne 0) {
        [Console]::Error.WriteLine('top-level version field is missing')
        exit 1
    }
    $versionTypeText = [string]$versionType
    if ($versionTypeText -ne 'string') {
        [Console]::Error.WriteLine('top-level version field must be a string')
        exit 1
    }
}

try {
    Set-Location -LiteralPath $rootFullPath -ErrorAction Stop
} catch {
    [Console]::Error.WriteLine('cannot enter ROOT')
    exit 1
}

$planOutput = & afdata plan apply --file 'app.json' --file 'lib.json' --set /version --text $versionArgument --require-existing --require-type string 2>$null
$planExit = $LASTEXITCODE
if ($planExit -ne 0) {
    [Console]::Error.WriteLine('unable to apply version update')
    exit 1
}

exit 0
