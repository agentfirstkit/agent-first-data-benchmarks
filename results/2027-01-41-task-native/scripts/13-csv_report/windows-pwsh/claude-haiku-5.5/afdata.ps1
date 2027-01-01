$ErrorActionPreference = 'Continue'

function Fail([string]$message) {
    [Console]::Error.WriteLine("error: $message")
    exit 1
}

$argv = @($args)
if ($argv.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
$rootArg = [string]$argv[0]
if ([string]::IsNullOrEmpty($rootArg)) { Fail 'ROOT is empty' }

$rootItem = Get-Item -LiteralPath $rootArg -Force -ErrorAction SilentlyContinue
if ($null -eq $rootItem) { Fail 'ROOT does not exist' }
if (-not $rootItem.PSIsContainer) { Fail 'ROOT is not a directory' }
if ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail 'ROOT is a link' }
$rootFull = $rootItem.FullName

$csvPath = [IO.Path]::Combine($rootFull, 'jobs.csv')
$outPath = [IO.Path]::Combine($rootFull, 'ready.json')

$csvItem = Get-Item -LiteralPath $csvPath -Force -ErrorAction SilentlyContinue
if ($null -eq $csvItem) { Fail 'missing input jobs.csv' }
if ($csvItem.PSIsContainer) { Fail 'jobs.csv is a directory' }
if ($csvItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail 'jobs.csv is a link' }

$outItem = Get-Item -LiteralPath $outPath -Force -ErrorAction SilentlyContinue
if ($null -ne $outItem) {
    if ($outItem.PSIsContainer) { Fail 'ready.json is a directory' }
    if ($outItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail 'ready.json is a link' }
}

# Strict UTF-8 check of the raw bytes before any parsing or writing.
$bytes = [IO.File]::ReadAllBytes($csvPath)
$strict = New-Object System.Text.UTF8Encoding($false, $true)
try { $null = $strict.GetString($bytes) } catch { Fail 'jobs.csv is not valid UTF-8' }

# afdata parses the CSV (quotes, widths, headers), filters, projects and
# publishes atomically only after the whole export succeeded.
$stdout = & afdata query $csvPath --input-format csv `
    --require-column id --require-column state --require-column title `
    --where /state --equals-text ready `
    --field id --at /id --field title --at /title `
    --to json --output-file $outPath --replace --under $rootFull 2>$null
$code = $LASTEXITCODE
if ($code -ne 0) { Fail 'afdata query failed; no files changed' }

$event = $null
try { $event = ($stdout | Out-String) | ConvertFrom-Json } catch { Fail 'unreadable afdata result' }
if ($null -eq $event -or $event.kind -ne 'result' -or $event.result.code -ne 'published') { Fail 'report was not published' }
if (-not (Test-Path -LiteralPath $outPath -PathType Leaf)) { Fail 'ready.json missing after publish' }
exit 0
