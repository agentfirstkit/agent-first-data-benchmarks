if ($args.Count -ne 1) {
    exit 1
}

$rootArgument = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArgument)) {
    exit 1
}

try {
    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
} catch {
    exit 1
}

if (-not [System.IO.Directory]::Exists($rootPath)) {
    exit 1
}

$monitorPath = [System.IO.Path]::Combine($rootPath, 'monitor.toml')
if (-not [System.IO.File]::Exists($monitorPath)) {
    exit 1
}

$attributes = [System.IO.File]::GetAttributes($monitorPath)
if (($attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
    exit 1
}

& afdata set $monitorPath '/delivery/alerts/enabled' --input-format toml --require-type boolean --expect '/delivery/alerts/enabled' --equals-json false --json true
$afdataExit = $LASTEXITCODE
if ($afdataExit -ne 0) {
    exit $afdataExit
}

exit 0
