function Fail([string]$Message) {
    [Console]::Error.WriteLine('error: ' + $Message)
    exit 1
}

if ($args.Count -ne 1) {
    Fail 'expected exactly one argument: ROOT'
}

$rootArg = [string]$args[0]
if ($rootArg.Length -eq 0) {
    Fail 'ROOT must not be empty'
}

try {
    $rootItem = Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop
} catch {
    Fail 'ROOT does not exist'
}

if (-not $rootItem.PSIsContainer) {
    Fail 'ROOT is not a directory'
}
if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
    Fail 'ROOT must not be a link'
}

$recordingPath = [IO.Path]::Combine($rootItem.FullName, 'recording.yaml')

try {
    $recordingItem = Get-Item -LiteralPath $recordingPath -Force -ErrorAction Stop
} catch {
    Fail 'recording.yaml does not exist'
}

if ($recordingItem.PSIsContainer) {
    Fail 'recording.yaml is not a regular file'
}
if (($recordingItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
    Fail 'recording.yaml must not be a link'
}

& afdata assert equals $recordingPath '/audio/capture' '--equals-json' 'true' '--input-format' 'yaml' *> $null
$assertCode = $LASTEXITCODE
if ($assertCode -ne 0) {
    Fail 'audio.capture is not boolean true in a valid YAML document'
}

& afdata set $recordingPath '/audio/capture' '--json' 'false' '--input-format' 'yaml' '--require-source-type' 'boolean' *> $null
$setCode = $LASTEXITCODE
if ($setCode -ne 0) {
    Fail 'failed to update audio.capture'
}

exit 0
