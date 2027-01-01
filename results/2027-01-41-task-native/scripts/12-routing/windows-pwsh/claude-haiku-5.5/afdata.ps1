$ErrorActionPreference = 'Stop'

function Stop-Run([string]$message) {
    [Console]::Error.WriteLine("error: $message")
    exit 1
}

function Get-AfType([string]$file, [string]$pointer) {
    $out = & afdata type $file $pointer --raw
    if ($LASTEXITCODE -ne 0) { Stop-Run "cannot read type of $pointer in $file" }
    return ((@($out)) -join '')
}

function Get-AfBool([string]$file, [string]$pointer) {
    $type = Get-AfType $file $pointer
    if ($type -ne 'boolean') { Stop-Run "$pointer in $file is not a boolean" }
    $out = & afdata bool equals $file $pointer --equals-json true --raw
    if ($LASTEXITCODE -ne 0) { Stop-Run "cannot read boolean $pointer in $file" }
    $text = ((@($out)) -join '')
    if ($text -eq 'true') { return $true }
    if ($text -eq 'false') { return $false }
    Stop-Run "unexpected boolean result for $pointer in $file"
}

if ($args.Count -ne 1) {
    [Console]::Error.WriteLine('usage: solution.ps1 ROOT')
    exit 2
}

$root = [string]$args[0]
if (-not (Test-Path -LiteralPath $root -PathType Container)) { Stop-Run "ROOT is not a directory" }

$policyFile = [IO.Path]::Combine($root, 'policy.json')
$primaryFile = [IO.Path]::Combine($root, 'primary.json')
$backupFile = [IO.Path]::Combine($root, 'backup.json')
$routesFile = [IO.Path]::Combine($root, 'routes.json')
$primaryDir = [IO.Path]::Combine($root, 'primary')
$backupDir = [IO.Path]::Combine($root, 'backup')

foreach ($required in @($policyFile)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { Stop-Run "missing file $required" }
}

$enabled = Get-AfBool $policyFile '/enabled'
if (-not $enabled) { exit 0 }

foreach ($required in @($primaryFile)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { Stop-Run "missing file $required" }
}
$primaryHealthy = Get-AfBool $primaryFile '/healthy'

if ($primaryHealthy) {
    $sourceDir = $primaryDir
} else {
    if (-not (Test-Path -LiteralPath $backupFile -PathType Leaf)) { Stop-Run "missing file $backupFile" }
    $backupHealthy = Get-AfBool $backupFile '/healthy'
    if (-not $backupHealthy) { Stop-Run 'neither primary nor backup is healthy' }
    $sourceDir = $backupDir
}

if (-not (Test-Path -LiteralPath $sourceDir -PathType Container)) { Stop-Run "missing directory $sourceDir" }

$null = & afdata query --directory $sourceDir --suffix .json `
    --require /live --type boolean `
    --require /name --type nonempty-string `
    --where /live --equals-json true `
    --select /name --unique --sort `
    --to json --output-file $routesFile --replace
if ($LASTEXITCODE -ne 0) { Stop-Run "cannot refresh $routesFile" }

exit 0
