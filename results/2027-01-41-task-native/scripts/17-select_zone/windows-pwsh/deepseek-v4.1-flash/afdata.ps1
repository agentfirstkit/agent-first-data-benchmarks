# Standalone Windows PowerShell 5.1 script for ROOT profile/zone update.

$argList = @($args)
if ($argList.Count -ne 1) { exit 1 }

$rootArg = [string]$argList[0]
if ($rootArg.Length -eq 0) { exit 1 }

try {
    $resolvedRoot = Resolve-Path -LiteralPath $rootArg -ErrorAction Stop
} catch {
    exit 1
}
if (@($resolvedRoot).Count -ne 1) { exit 1 }

$rootPath = [string]$resolvedRoot.ProviderPath
if (-not [System.IO.Directory]::Exists($rootPath)) { exit 1 }

$contextPath = [System.IO.Path]::Combine($rootPath, 'context.json')
if (-not [System.IO.File]::Exists($contextPath)) { exit 1 }

$contextTypeOut = & afdata type $contextPath --raw 2>$null
$contextTypeStatus = $LASTEXITCODE
if ($contextTypeStatus -ne 0) { exit 1 }
if ((@($contextTypeOut) -join "`n") -cne 'object') { exit 1 }

$holdOut = & afdata bool equals $contextPath /profile --equals-text=hold --raw 2>$null
$holdStatus = $LASTEXITCODE
if ($holdStatus -ne 0) { exit 1 }
$holdText = (@($holdOut) -join "`n")
if ($holdText -ceq 'true') { exit 0 }
if ($holdText -cne 'false') { exit 1 }

$homeOut = & afdata bool equals $contextPath /profile --equals-text=home --raw 2>$null
$homeStatus = $LASTEXITCODE
if ($homeStatus -ne 0) { exit 1 }
$homeText = (@($homeOut) -join "`n")

if ($homeText -ceq 'true') {
    $targetZone = 'local'
} elseif ($homeText -ceq 'false') {
    $awayOut = & afdata bool equals $contextPath /profile --equals-text=away --raw 2>$null
    $awayStatus = $LASTEXITCODE
    if ($awayStatus -ne 0) { exit 1 }
    $awayText = (@($awayOut) -join "`n")
    if ($awayText -ceq 'true') {
        $targetZone = 'edge'
    } elseif ($awayText -ceq 'false') {
        exit 1
    } else {
        exit 1
    }
} else {
    exit 1
}

$clientPath = [System.IO.Path]::Combine($rootPath, 'client.json')
if (-not [System.IO.File]::Exists($clientPath)) { exit 1 }

$clientTypeOut = & afdata type $clientPath --raw 2>$null
$clientTypeStatus = $LASTEXITCODE
if ($clientTypeStatus -ne 0) { exit 1 }
if ((@($clientTypeOut) -join "`n") -cne 'object') { exit 1 }

$networkTypeOut = & afdata type $clientPath /network --raw 2>$null
$networkTypeStatus = $LASTEXITCODE
if ($networkTypeStatus -ne 0) { exit 1 }
if ((@($networkTypeOut) -join "`n") -cne 'object') { exit 1 }

$zoneTypeOut = & afdata type $clientPath /network/zone --raw 2>$null
$zoneTypeStatus = $LASTEXITCODE
if ($zoneTypeStatus -ne 0) { exit 1 }
if ((@($zoneTypeOut) -join "`n") -cne 'string') { exit 1 }

$zoneEqualOut = & afdata bool equals $clientPath /network/zone "--equals-text=$targetZone" --raw 2>$null
$zoneEqualStatus = $LASTEXITCODE
if ($zoneEqualStatus -ne 0) { exit 1 }
$zoneEqualText = (@($zoneEqualOut) -join "`n")
if ($zoneEqualText -ceq 'true') { exit 0 }
if ($zoneEqualText -cne 'false') { exit 1 }

$setOut = & afdata set $clientPath /network/zone --text $targetZone --require-existing --require-source-type string 2>$null
$setStatus = $LASTEXITCODE
if ($setStatus -ne 0) { exit 1 }

exit 0
