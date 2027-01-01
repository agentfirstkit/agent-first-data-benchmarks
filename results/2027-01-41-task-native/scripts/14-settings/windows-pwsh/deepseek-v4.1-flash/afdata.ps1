$ErrorActionPreference = 'Stop'

if ($args.Count -ne 1) {
    [Console]::Error.WriteLine('Expected exactly one ROOT argument.')
    exit 1
}

$rootArg = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArg)) {
    [Console]::Error.WriteLine('ROOT argument is empty.')
    exit 1
}

try {
    $rootItem = Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop
} catch {
    [Console]::Error.WriteLine('ROOT does not exist or cannot be accessed.')
    exit 1
}

if ($null -eq $rootItem -or -not $rootItem.PSIsContainer -or $rootItem.PSProvider.Name -ne 'FileSystem') {
    [Console]::Error.WriteLine('ROOT must be a directory.')
    exit 1
}

$rootPath = $rootItem.FullName
$settingsPath = Join-Path -Path $rootPath -ChildPath 'settings.json'

if (-not [System.IO.File]::Exists($settingsPath)) {
    [Console]::Error.WriteLine('settings.json is missing.')
    exit 1
}

$valueText = & afdata bool equals $settingsPath '/sync/enabled' '--equals-json' 'true' '--raw'
$boolExit = $LASTEXITCODE
if ($boolExit -ne 0) {
    exit 1
}

if ($valueText -is [System.Array]) {
    $valueText = ($valueText -join "`n").Trim()
} else {
    $valueText = ([string]$valueText).Trim()
}

if ($valueText -ceq 'true') {
    exit 0
}

if ($valueText -cne 'false') {
    [Console]::Error.WriteLine('Could not determine the current enabled value.')
    exit 1
}

$null = & afdata set $settingsPath '/sync/enabled' '--json' 'true' '--require-existing' '--require-type' 'boolean' '--expect' '/sync/enabled' '--equals-json' 'false'
$setExit = $LASTEXITCODE
if ($setExit -ne 0) {
    exit 1
}

exit 0
