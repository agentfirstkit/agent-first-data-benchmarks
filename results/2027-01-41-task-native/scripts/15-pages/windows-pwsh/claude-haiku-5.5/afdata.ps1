$ErrorActionPreference = 'Stop'

function Exit-Fail([string]$message) {
    [Console]::Error.WriteLine('error: ' + $message)
    exit 1
}

function Test-Link($item) {
    return [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

# Positional arguments only: ROOT
$argList = @($args)
if ($argList.Count -ne 1) {
    Exit-Fail 'usage: solution.ps1 ROOT'
}
$rootArg = [string]$argList[0]
if ([string]::IsNullOrEmpty($rootArg)) {
    Exit-Fail 'ROOT is empty'
}

# ROOT must be an existing real directory
$rootItem = $null
try {
    $rootItem = Get-Item -LiteralPath $rootArg -Force
} catch {
    Exit-Fail 'ROOT does not exist'
}
if (-not $rootItem.PSIsContainer) { Exit-Fail 'ROOT is not a directory' }
if (Test-Link $rootItem) { Exit-Fail 'ROOT is a link' }
$rootFull = $rootItem.FullName

# feed.jsonl must be a regular file inside ROOT
$feedPath = [IO.Path]::Combine($rootFull, 'feed.jsonl')
if (-not (Test-Path -LiteralPath $feedPath -PathType Leaf)) {
    Exit-Fail 'feed.jsonl is missing or not a regular file'
}
$feedItem = Get-Item -LiteralPath $feedPath -Force
if (Test-Link $feedItem) { Exit-Fail 'feed.jsonl is a link' }

# names.json, if present, must be a regular file
$outPath = [IO.Path]::Combine($rootFull, 'names.json')
if (Test-Path -LiteralPath $outPath) {
    $outItem = Get-Item -LiteralPath $outPath -Force
    if ($outItem.PSIsContainer -or (Test-Link $outItem)) {
        Exit-Fail 'names.json is not a regular file'
    }
}

# Check the whole protocol-v1 invocation before anything is written
& afdata validate $feedPath --contract event-stream --input-format jsonl | Out-Null
if ($LASTEXITCODE -ne 0) { Exit-Fail 'feed.jsonl is not a valid protocol-v1 event stream' }

# Rows are checked before filtering; the file is published atomically only on success
& afdata query --from-events $feedPath --uncounted-events `
    --items /rows `
    --require /active --type boolean `
    --require /name --type nonempty-string `
    --where /active --equals-json true `
    --select /name --unique --sort `
    --output-file $outPath --replace | Out-Null
if ($LASTEXITCODE -ne 0) { Exit-Fail 'feed.jsonl rows are invalid; names.json unchanged' }

if (-not (Test-Path -LiteralPath $outPath -PathType Leaf)) { Exit-Fail 'names.json was not written' }
exit 0
