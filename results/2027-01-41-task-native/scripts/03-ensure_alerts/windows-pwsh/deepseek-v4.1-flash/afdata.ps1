if ($args.Count -ne 1) {
    exit 1
}

$RootArg = $args[0]
if ([string]::IsNullOrEmpty($RootArg)) {
    exit 1
}

try {
    $RootItem = Get-Item -LiteralPath $RootArg -Force -ErrorAction Stop
} catch {
    exit 1
}
if (-not $RootItem.PSIsContainer) {
    exit 1
}

$MonitorPath = Join-Path -Path $RootItem.FullName -ChildPath 'monitor.toml'

try {
    $MonitorItem = Get-Item -LiteralPath $MonitorPath -Force -ErrorAction Stop
} catch {
    exit 1
}
if ($MonitorItem.PSIsContainer) {
    exit 1
}

$Pointer = '/delivery/alerts/enabled'

$TypeOutput = & afdata type $MonitorPath $Pointer --raw
$TypeStatus = $LASTEXITCODE
if ($TypeStatus -ne 0) {
    exit $TypeStatus
}
$TypeText = ($TypeOutput -join '')
if ($TypeText -cne 'boolean') {
    exit 1
}

$BoolOutput = & afdata bool equals $MonitorPath $Pointer --raw --equals-json true
$BoolStatus = $LASTEXITCODE
if ($BoolStatus -ne 0) {
    exit $BoolStatus
}
$BoolText = ($BoolOutput -join '')

if ($BoolText -ceq 'true') {
    exit 0
}
if ($BoolText -cne 'false') {
    exit 1
}

$SetOutput = & afdata set $MonitorPath $Pointer --json true --require-type boolean --when $Pointer --equals-json false
$SetStatus = $LASTEXITCODE
if ($SetStatus -ne 0) {
    exit $SetStatus
}

exit 0
