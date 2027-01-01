$rootArg = $null
if ($args.Count -ne 1) { exit 1 }
$rootArg = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArg)) { exit 1 }

try {
    $currentDir = (Get-Location -PSProvider FileSystem).ProviderPath
    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    }
    else {
        $rootFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($currentDir, $rootArg))
    }
}
catch {
    exit 1
}

$requestPath = [System.IO.Path]::Combine($rootFull, 'request.json')

$requestType = & afdata type $requestPath --raw 2>$null
$exitCode = $LASTEXITCODE
if ($exitCode -ne 0) { exit 1 }
if (([string]($requestType -join '')) -cne 'object') { exit 1 }

$sendOut = & afdata read $requestPath /send --require-type boolean --raw 2>$null
$exitCode = $LASTEXITCODE
if ($exitCode -ne 0) { exit 1 }
$sendValue = [string]($sendOut -join '')
if ($sendValue -ceq 'false') { exit 0 }
if ($sendValue -cne 'true') { exit 1 }

& afdata assert equals $requestPath /lane --equals-text fast *> $null
$exitCode = $LASTEXITCODE
if ($exitCode -eq 0) {
    $lane = 'fast'
}
else {
    & afdata assert equals $requestPath /lane --equals-text slow *> $null
    $exitCode = $LASTEXITCODE
    if ($exitCode -eq 0) {
        $lane = 'slow'
    }
    else {
        exit 1
    }
}

if ($lane -ceq 'fast') {
    $approvalPath = [System.IO.Path]::Combine($rootFull, 'approval.json')

    $approvalType = & afdata type $approvalPath --raw 2>$null
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) { exit 1 }
    if (([string]($approvalType -join '')) -cne 'object') { exit 1 }

    $approvedOut = & afdata read $approvalPath /approved --require-type boolean --raw 2>$null
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) { exit 1 }
    if (([string]($approvedOut -join '')) -cne 'true') { exit 1 }
}

$selectedDir = [System.IO.Path]::Combine($rootFull, $lane)
$infoPath = [System.IO.Path]::Combine($selectedDir, 'info.json')

$infoType = & afdata type $infoPath --raw 2>$null
$exitCode = $LASTEXITCODE
if ($exitCode -ne 0) { exit 1 }
if (([string]($infoType -join '')) -cne 'object') { exit 1 }

$readyOut = & afdata read $infoPath /ready --require-type boolean --raw 2>$null
$exitCode = $LASTEXITCODE
if ($exitCode -ne 0) { exit 1 }
if (([string]($readyOut -join '')) -cne 'true') { exit 1 }

$outDir = [System.IO.Path]::Combine($rootFull, 'out')
$manifest = '["payload.bin","receipt.txt"]'
$stageOutput = $manifest | & afdata file stage --files - --root $selectedDir --leaf-only --destination $outDir --require-count 2 --under $rootFull 2>$null
$exitCode = $LASTEXITCODE
if ($exitCode -ne 0) { exit 1 }

exit 0
