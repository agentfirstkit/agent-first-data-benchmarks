$ErrorActionPreference = 'Stop'

function Fail([string]$message) {
    [Console]::Error.WriteLine("error: $message")
    exit 1
}

# Positional arguments: ROOT VERSION (read from $args; no param block)
if ($args.Count -ne 2) { Fail 'usage: solution.ps1 ROOT VERSION' }
$rootArg = [string]$args[0]
$versionArg = [string]$args[1]

if ([string]::IsNullOrEmpty($rootArg)) { Fail 'ROOT is empty' }
if ($versionArg -cnotmatch '^[0-9]+(\.[0-9]+)*$') { Fail 'VERSION must be a dotted numeric version' }

# ROOT must be an existing real directory
if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Fail 'ROOT is not a directory' }
$rootItem = Get-Item -LiteralPath $rootArg -Force
if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'ROOT is a link' }
$rootFull = $rootItem.FullName

# package.json must be a regular file inside ROOT
$pkgPath = Join-Path -Path $rootFull -ChildPath 'package.json'
if (-not (Test-Path -LiteralPath $pkgPath -PathType Leaf)) { Fail 'package.json missing' }
$pkgItem = Get-Item -LiteralPath $pkgPath -Force
if (($pkgItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'package.json is a link' }

# Validate JSON and types before any change (afdata parses and checks types)
$topType = (& afdata type $pkgPath --raw 2>$null)
if ($LASTEXITCODE -ne 0) { Fail 'package.json is not valid JSON' }
if ([string]$topType -cne 'object') { Fail 'top-level JSON value is not an object' }

$privateOk = (& afdata bool equals $pkgPath /private --equals-json true --raw 2>$null)
if ($LASTEXITCODE -ne 0) { Fail 'private check failed' }
if ([string]$privateOk -cne 'true') { Fail 'top-level private is not boolean true' }

$privateType = (& afdata type $pkgPath /private --raw 2>$null)
if ($LASTEXITCODE -ne 0 -or [string]$privateType -cne 'boolean') { Fail 'private is not boolean' }

$versionType = (& afdata type $pkgPath /version --raw 2>$null)
if ($LASTEXITCODE -ne 0 -or [string]$versionType -cne 'string') { Fail 'version is missing or not a string' }

# Single targeted write; afdata preserves all other bytes and key spellings
$setOut = (& afdata set $pkgPath /version --text $versionArg --require-existing --require-type string --output json --output-to stdout 2>$null)
$setRc = $LASTEXITCODE
if ($setRc -ne 0) { Fail 'version update failed' }
$setText = (@($setOut) -join "`n")
$event = $null
try { $event = $setText | ConvertFrom-Json } catch { Fail 'unexpected update output' }
if ($null -eq $event -or [string]$event.kind -cne 'result' -or [string]$event.result.code -cne 'document_set') {
    Fail 'version update not confirmed'
}

exit 0
