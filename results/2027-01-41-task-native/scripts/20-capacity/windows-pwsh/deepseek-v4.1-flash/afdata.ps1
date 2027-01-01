if ($args.Count -lt 1) { exit 1 }

$rootArgument = $args[0]
if ($null -eq $rootArgument) { exit 1 }

try {
    $rootPath = [System.IO.Path]::GetFullPath([string]$rootArgument)
} catch {
    exit 1
}
if (-not [System.IO.Directory]::Exists($rootPath)) { exit 1 }

$queuePath = [System.IO.Path]::Combine($rootPath, 'queue.json')
$loadsPath = [System.IO.Path]::Combine($rootPath, 'loads.json')
if (-not [System.IO.File]::Exists($queuePath)) { exit 1 }

$queueRootType = & afdata type $queuePath --raw 2>$null
$afdStatus = $LASTEXITCODE
if ($afdStatus -ne 0) { exit 1 }
if ($queueRootType -isnot [string] -or $queueRootType -cne 'object') { exit 1 }

$oldState = & afdata read $queuePath /state --raw --to text --require-type string 2>$null
$afdStatus = $LASTEXITCODE
if ($afdStatus -ne 0) { exit 1 }
if ($oldState -isnot [string]) { exit 1 }

if ($oldState -ceq 'closed') { exit 0 }
if ($oldState -cne 'open' -and $oldState -cne 'full') { exit 1 }

if (-not [System.IO.File]::Exists($loadsPath)) { exit 1 }

$loadsRootType = & afdata type $loadsPath --raw 2>$null
$afdStatus = $LASTEXITCODE
if ($afdStatus -ne 0) { exit 1 }
if ($loadsRootType -isnot [string] -or $loadsRootType -cne 'object') { exit 1 }

function Read-ValidatedInteger {
    param(
        [string]$DocumentPath,
        [string]$Pointer
    )

    $rawInteger = & afdata read $DocumentPath $Pointer --raw --to text --require-type integer 2>$null
    $status = $LASTEXITCODE
    if ($status -ne 0) { exit 1 }
    if ($rawInteger -isnot [string]) { exit 1 }

    $ignored = & afdata assert compare $DocumentPath $Pointer --gte 0 --lte 9999 2>$null
    $status = $LASTEXITCODE
    if ($status -ne 0) { exit 1 }

    try {
        return [int]::Parse($rawInteger, [System.Globalization.CultureInfo]::InvariantCulture)
    } catch {
        exit 1
    }
}

$leftValue = Read-ValidatedInteger -DocumentPath $loadsPath -Pointer '/left'
$rightValue = Read-ValidatedInteger -DocumentPath $loadsPath -Pointer '/right'
$limitValue = Read-ValidatedInteger -DocumentPath $loadsPath -Pointer '/limit'

if (($leftValue + $rightValue) -ge $limitValue) {
    $newState = 'full'
} else {
    $newState = 'open'
}

$setResult = & afdata set $queuePath /state --text $newState --expect /state --equals-text $oldState 2>$null
$afdStatus = $LASTEXITCODE
if ($afdStatus -ne 0) { exit 1 }

exit 0
