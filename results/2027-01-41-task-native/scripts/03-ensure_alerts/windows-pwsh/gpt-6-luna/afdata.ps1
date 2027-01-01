$ErrorActionPreference = 'Stop'

function Stop-WithError([string]$Message) {
    [Console]::Error.WriteLine($Message)
    exit 1
}

if ($args.Count -ne 1) {
    Stop-WithError 'Expected exactly one positional argument: ROOT.'
}

try {
    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
} catch {
    Stop-WithError 'ROOT is not a valid directory path.'
}

if (-not [System.IO.Directory]::Exists($rootPath)) {
    Stop-WithError 'ROOT must be an existing directory.'
}

$tomlPath = [System.IO.Path]::Combine($rootPath, 'monitor.toml')
if (-not [System.IO.File]::Exists($tomlPath)) {
    Stop-WithError 'monitor.toml is missing or is not a regular file.'
}

# Read and type-check before any write. afdata parses TOML and reports missing
# paths, malformed documents, and non-boolean values as failures.
$readOutput = & afdata read $tomlPath '/delivery/alerts/enabled' --raw --require-type boolean
$readStatus = $LASTEXITCODE
if ($readStatus -ne 0) {
    Stop-WithError 'Could not read a valid boolean at delivery.alerts.enabled.'
}

$enabledValue = ([string]::Join('', [string[]]@($readOutput))).Trim()
if ($enabledValue -ceq 'true') {
    exit 0
}
if ($enabledValue -cne 'false') {
    Stop-WithError 'afdata returned an unexpected value for delivery.alerts.enabled.'
}

# afdata stages and publishes a scalar edit while preserving surrounding bytes.
# The expectation guards against changing a value other than the validated false.
& afdata set $tomlPath '/delivery/alerts/enabled' --json true --require-existing --require-type boolean --expect '/delivery/alerts/enabled' --equals-json false
$writeStatus = $LASTEXITCODE
if ($writeStatus -ne 0) {
    Stop-WithError 'Could not enable delivery.alerts.enabled.'
}

exit 0
