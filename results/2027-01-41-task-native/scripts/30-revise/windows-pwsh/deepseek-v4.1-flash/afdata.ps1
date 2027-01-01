# Replace exactly one literal occurrence in message.txt using afdata.
# Positional arguments: ROOT OLD NEW

$ErrorActionPreference = 'Continue'

if ($args.Count -ne 3) {
    exit 2
}

$rootArg = $args[0]
$oldText = $args[1]
$newText = $args[2]

if ($null -eq $rootArg -or $null -eq $oldText -or $null -eq $newText) {
    exit 2
}
if ($rootArg -isnot [string] -or $oldText -isnot [string] -or $newText -isnot [string]) {
    exit 2
}
if ($rootArg.Length -eq 0 -or $oldText.Length -eq 0) {
    exit 2
}

# Validate that ROOT is an existing directory, resolving relative paths literally.
if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) {
    exit 2
}
try {
    $rootPath = (Resolve-Path -LiteralPath $rootArg).ProviderPath
} catch {
    exit 2
}
if ([string]::IsNullOrEmpty($rootPath)) {
    exit 2
}
if (-not [System.IO.Directory]::Exists($rootPath)) {
    exit 2
}

# Validate that message.txt is an existing regular file inside ROOT.
$messagePath = [System.IO.Path]::Combine($rootPath, 'message.txt')
if (-not [System.IO.File]::Exists($messagePath)) {
    exit 2
}
try {
    $messageInfo = New-Object System.IO.FileInfo($messagePath)
} catch {
    exit 2
}
if (-not $messageInfo.Exists -or (($messageInfo.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0)) {
    exit 2
}

# Pass arbitrary literal values through the environment to avoid option parsing
# and command-line quoting issues.
$oldVar = 'AFDATA_MESSAGE_REPLACE_OLD'
$newVar = 'AFDATA_MESSAGE_REPLACE_NEW'
[System.Environment]::SetEnvironmentVariable($oldVar, $oldText, [System.EnvironmentVariableTarget]::Process)
if ($newText.Length -gt 0) {
    [System.Environment]::SetEnvironmentVariable($newVar, $newText, [System.EnvironmentVariableTarget]::Process)
} else {
    [System.Environment]::SetEnvironmentVariable($newVar, $null, [System.EnvironmentVariableTarget]::Process)
}

# First validate UTF-8 and require exactly one nonoverlapping literal match.
& afdata text find $messagePath --text-env $oldVar --count 1 --max-input-bytes 268435456 --output plain --output-to stdout 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
    exit 2
}

# Perform the single literal replacement; --count 1 refuses any other count.
if ($newText.Length -gt 0) {
    & afdata text replace $messagePath --old-env $oldVar --new-env $newVar --count 1 --max-input-bytes 268435456 --max-output-bytes 268435456 --output plain --output-to stdout 2>$null | Out-Null
} else {
    & afdata text replace $messagePath --old-env $oldVar --new= --count 1 --max-input-bytes 268435456 --max-output-bytes 268435456 --output plain --output-to stdout 2>$null | Out-Null
}
if ($LASTEXITCODE -ne 0) {
    exit 2
}

exit 0
