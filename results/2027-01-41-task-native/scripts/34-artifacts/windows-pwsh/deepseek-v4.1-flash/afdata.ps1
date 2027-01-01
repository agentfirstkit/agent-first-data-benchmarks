if ($args.Count -ne 1) {
    [Console]::Error.WriteLine('Expected exactly one ROOT argument.')
    exit 1
}

$rootInput = [string]$args[0]
if ([string]::IsNullOrEmpty($rootInput)) {
    [Console]::Error.WriteLine('ROOT must not be empty.')
    exit 1
}

try {
    $basePath = (Get-Location).ProviderPath
    if ([System.IO.Path]::IsPathRooted($rootInput)) {
        $rootFullPath = [System.IO.Path]::GetFullPath($rootInput)
    } else {
        $combinedPath = [System.IO.Path]::Combine($basePath, $rootInput)
        $rootFullPath = [System.IO.Path]::GetFullPath($combinedPath)
    }
    $buildPath = [System.IO.Path]::Combine($rootFullPath, 'build')
    $stagePath = [System.IO.Path]::Combine($rootFullPath, 'stage')
} catch {
    [Console]::Error.WriteLine('Invalid ROOT path.')
    exit 1
}

& afdata file stage "--destination=$stagePath" "--directory=$buildPath" --recursive --suffix=.zip --require-count=2 --max-input-bytes=9007199254740991
$exitCode = $LASTEXITCODE
exit $exitCode
