# Process feed.jsonl as one protocol-v1 invocation and publish active names.
$ErrorActionPreference = 'Continue'

if ($args.Count -ne 1) {
    exit 1
}

$rootArg = [string]$args[0]
if ($rootArg.Length -eq 0) {
    exit 1
}

try {
    $baseDir = (Get-Location -PSProvider FileSystem).ProviderPath
    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootPath = [System.IO.Path]::GetFullPath($rootArg)
    }
    else {
        $rootPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($baseDir, $rootArg))
    }
}
catch {
    exit 1
}

try {
    $rootItem = Get-Item -LiteralPath $rootPath -Force -ErrorAction Stop
}
catch {
    exit 1
}

if (-not $rootItem.PSIsContainer) {
    exit 1
}
if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    exit 1
}

$feedPath = [System.IO.Path]::Combine($rootPath, 'feed.jsonl')
$namesPath = [System.IO.Path]::Combine($rootPath, 'names.json')

try {
    $feedItem = Get-Item -LiteralPath $feedPath -Force -ErrorAction Stop
}
catch {
    exit 1
}

if ($feedItem.PSIsContainer) {
    exit 1
}
if (($feedItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    exit 1
}

$namesItem = $null
try {
    $namesItem = Get-Item -LiteralPath $namesPath -Force -ErrorAction SilentlyContinue
}
catch {
    $namesItem = $null
}

if ($null -ne $namesItem) {
    if ($namesItem.PSIsContainer) {
        exit 1
    }
    if (($namesItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        exit 1
    }
}
elseif ([System.IO.Directory]::Exists($namesPath)) {
    exit 1
}

try {
    $validateOutput = & afdata validate $feedPath --contract event-stream --input-format jsonl 2>&1
}
catch {
    exit 1
}
$validateExit = $LASTEXITCODE
if ($validateExit -ne 0) {
    if ($null -ne $validateOutput) {
        $validateText = @($validateOutput | ForEach-Object { $_.ToString() }) -join "`n"
        if ($validateText.Length -gt 0) {
            [Console]::Error.WriteLine($validateText)
        }
    }
    exit 1
}

try {
    $publishOutput = & afdata query --from-events $feedPath --uncounted-events --items /rows --require /active --type boolean --require /name --type nonempty-string --where /active --equals-json true --select /name --sort --unique --to json --output-file $namesPath --replace --under $rootPath 2>&1
}
catch {
    exit 1
}
$publishExit = $LASTEXITCODE
if ($publishExit -ne 0) {
    if ($null -ne $publishOutput) {
        $publishText = @($publishOutput | ForEach-Object { $_.ToString() }) -join "`n"
        if ($publishText.Length -gt 0) {
            [Console]::Error.WriteLine($publishText)
        }
    }
    exit 1
}

exit 0
