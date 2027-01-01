if ($args.Count -lt 1) {
    exit 1
}

$rootArg = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArg)) {
    exit 1
}

try {
    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    }
    else {
        $baseDir = (Get-Location).ProviderPath
        $rootFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($baseDir, $rootArg))
    }
    $workerPath = [System.IO.Path]::Combine($rootFull, 'worker.json')
}
catch {
    exit 1
}

$activeRaw = & afdata read $workerPath '/active' '--require-type' 'boolean' '--raw' 2>$null
if ($LASTEXITCODE -ne 0) {
    exit 1
}
if ($activeRaw -ceq 'false') {
    exit 0
}
if ($activeRaw -cne 'true') {
    exit 1
}

$attemptsRaw = & afdata read $workerPath '/attempts' '--require-type' 'integer' '--raw' 2>$null
if ($LASTEXITCODE -ne 0) {
    exit 1
}
if ($attemptsRaw -ceq '6') {
    exit 0
}

$setResult = & afdata set $workerPath '/attempts' '--json' '6' '--require-existing' '--require-source-type' 'integer' '--when' '/active' '--equals-json' 'true' '--output' 'plain' 2>$null
if ($LASTEXITCODE -ne 0) {
    exit 1
}
if ([string]::IsNullOrWhiteSpace([string]$setResult)) {
    exit 1
}

exit 0
