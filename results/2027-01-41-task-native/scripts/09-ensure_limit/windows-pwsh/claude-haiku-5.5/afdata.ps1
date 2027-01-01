$ErrorActionPreference = 'Stop'

function Fail-Run([string]$message) {
    [Console]::Error.WriteLine($message)
    exit 1
}

$argList = @($args)
if ($argList.Count -ne 1) {
    Fail-Run 'usage: solution.ps1 ROOT'
}
$rootText = [string]$argList[0]
if ([string]::IsNullOrEmpty($rootText)) {
    Fail-Run 'ROOT is empty'
}

$baseDir = (Get-Location).ProviderPath
try {
    $rootFull = [IO.Path]::GetFullPath([IO.Path]::Combine($baseDir, $rootText))
} catch {
    Fail-Run 'ROOT is not a valid path'
}

if (-not (Test-Path -LiteralPath $rootFull -PathType Container)) {
    Fail-Run 'ROOT is not a directory'
}
$rootItem = Get-Item -LiteralPath $rootFull -Force
if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
    Fail-Run 'ROOT is a link'
}

$target = [IO.Path]::Combine($rootFull, 'engine.json')
if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
    Fail-Run 'engine.json is missing or not a regular file'
}
$targetItem = Get-Item -LiteralPath $target -Force
if (($targetItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
    Fail-Run 'engine.json is a link'
}

# Validate: parse (rejects malformed JSON and duplicate keys), pointer exists, JSON integer type.
$null = & afdata read $target /limits/workers --raw --require-source-type integer
if ($LASTEXITCODE -ne 0) {
    Fail-Run 'engine.json: limits.workers is missing, malformed or not an integer'
}

# Already 12: succeed unchanged.
$already = & afdata bool equals $target /limits/workers --equals-json 12 --raw
if ($LASTEXITCODE -ne 0) {
    Fail-Run 'engine.json: comparison failed'
}
if ((@($already) -join '').Trim() -eq 'true') {
    exit 0
}

# Replace only the scalar; afdata preserves surrounding bytes and key spelling.
$null = & afdata set $target /limits/workers --json 12 --require-existing --require-source-type integer --output-to stdout
if ($LASTEXITCODE -ne 0) {
    Fail-Run 'engine.json: update failed'
}

$after = & afdata bool equals $target /limits/workers --equals-json 12 --raw
if ($LASTEXITCODE -ne 0 -or (@($after) -join '').Trim() -ne 'true') {
    Fail-Run 'engine.json: verification failed'
}

exit 0
