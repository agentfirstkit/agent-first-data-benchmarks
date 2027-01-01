if ($args.Count -ne 1) {
    [Console]::Error.WriteLine('usage: solution.ps1 ROOT')
    exit 1
}

$rootArg = $args[0]
if ($null -eq $rootArg) {
    [Console]::Error.WriteLine('missing ROOT')
    exit 1
}

try {
    $rootPath = [System.IO.Path]::GetFullPath([string]$rootArg)
}
catch {
    [Console]::Error.WriteLine('invalid ROOT path')
    exit 1
}

if (-not [System.IO.Directory]::Exists($rootPath)) {
    [Console]::Error.WriteLine('ROOT is not a directory')
    exit 1
}

$enginePath = [System.IO.Path]::Combine($rootPath, 'engine.json')
if (-not [System.IO.File]::Exists($enginePath)) {
    [Console]::Error.WriteLine('engine.json is missing')
    exit 1
}

$readArgs = @(
    'read',
    $enginePath,
    '/limits/workers',
    '--require-type',
    'integer',
    '--raw'
)
$current = & afdata @readArgs 2>$null
$readCode = $LASTEXITCODE
if ($readCode -ne 0) {
    [Console]::Error.WriteLine('engine.json is invalid or limits.workers is not an integer')
    exit 1
}

$currentText = [string]$current
if ($currentText -ceq '12') {
    exit 0
}

$setArgs = @(
    'set',
    $enginePath,
    '/limits/workers',
    '--require-existing',
    '--json',
    '12'
)
$null = & afdata @setArgs 2>$null
$setCode = $LASTEXITCODE
if ($setCode -ne 0) {
    [Console]::Error.WriteLine('failed to update limits.workers')
    exit 1
}

$verifyArgs = @(
    'read',
    $enginePath,
    '/limits/workers',
    '--require-type',
    'integer',
    '--raw'
)
$verify = & afdata @verifyArgs 2>$null
$verifyCode = $LASTEXITCODE
if ($verifyCode -ne 0 -or [string]$verify -cne '12') {
    [Console]::Error.WriteLine('failed to verify limits.workers')
    exit 1
}

exit 0
