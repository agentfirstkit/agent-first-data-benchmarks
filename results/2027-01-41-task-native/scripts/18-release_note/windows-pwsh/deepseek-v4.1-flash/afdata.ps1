$ErrorActionPreference = 'Stop'

if ($args.Count -ne 2) {
    [Console]::Error.WriteLine('usage: solution.ps1 ROOT VERSION')
    exit 1
}

$rootArg = [string]$args[0]
$versionArg = [string]$args[1]

if ([string]::IsNullOrEmpty($rootArg)) {
    [Console]::Error.WriteLine('invalid root path')
    exit 1
}

if (-not ($versionArg -cmatch '\A[0-9]+(?:\.[0-9]+)+\z')) {
    [Console]::Error.WriteLine('invalid version')
    exit 1
}

try {
    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    } else {
        $basePath = (Get-Location).ProviderPath
        $rootFull = [System.IO.Path]::GetFullPath(
            [System.IO.Path]::Combine($basePath, $rootArg)
        )
    }
} catch {
    [Console]::Error.WriteLine('invalid root path')
    exit 1
}

if (-not [System.IO.Directory]::Exists($rootFull)) {
    [Console]::Error.WriteLine('root is not a directory')
    exit 1
}

$packagePath = [System.IO.Path]::Combine($rootFull, 'package.json')
if (-not [System.IO.File]::Exists($packagePath)) {
    [Console]::Error.WriteLine('package.json is missing')
    exit 1
}

$privateValue = & afdata read $packagePath /private --raw --require-type boolean 2>$null
if ($LASTEXITCODE -ne 0) {
    [Console]::Error.WriteLine('invalid JSON or missing boolean private')
    exit 1
}
if ([string]$privateValue -cne 'true') {
    [Console]::Error.WriteLine('top-level private must be true')
    exit 1
}

$null = & afdata read $packagePath /version --raw --require-type string 2>$null
if ($LASTEXITCODE -ne 0) {
    [Console]::Error.WriteLine('missing string version')
    exit 1
}

$null = & afdata set $packagePath /version --text $versionArg `
    --require-existing --require-type string `
    --expect /private --equals-json true 2>$null
if ($LASTEXITCODE -ne 0) {
    [Console]::Error.WriteLine('failed to update version')
    exit 1
}

exit 0
