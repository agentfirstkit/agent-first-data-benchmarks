$rootCount = $args.Count
if ($rootCount -lt 1) { exit 1 }
$rootText = [string]$args[0]
if ([string]::IsNullOrEmpty($rootText)) { exit 1 }
try {
    $rootFull = [System.IO.Path]::GetFullPath($rootText)
} catch {
    exit 1
}
$releaseFile = [System.IO.Path]::Combine($rootFull, 'release.json')
$appFile = [System.IO.Path]::Combine($rootFull, 'app.json')
$workerFile = [System.IO.Path]::Combine($rootFull, 'worker.json')

$authValue = & afdata read $releaseFile '/authorized' '--raw' '--require-type' 'boolean' '--input-format' 'json' 2>$null
$authExit = $LASTEXITCODE
if ($authExit -ne 0) { exit 1 }
if ($authValue -eq 'false') { exit 0 }
if ($authValue -ne 'true') { exit 1 }

$appMode = 'invalid'
$appLegacyOut = & afdata bool equals $appFile '/mode' '--equals-text' 'legacy' '--raw' '--input-format' 'json' 2>$null
$appLegacyExit = $LASTEXITCODE
if ($appLegacyExit -eq 0) {
    if ($appLegacyOut -eq 'true') {
        $appMode = 'legacy'
    } elseif ($appLegacyOut -eq 'false') {
        $appModernOut = & afdata bool equals $appFile '/mode' '--equals-text' 'modern' '--raw' '--input-format' 'json' 2>$null
        $appModernExit = $LASTEXITCODE
        if ($appModernExit -eq 0 -and $appModernOut -eq 'true') {
            $appMode = 'modern'
        }
    }
}

$workerMode = 'invalid'
$workerLegacyOut = & afdata bool equals $workerFile '/mode' '--equals-text' 'legacy' '--raw' '--input-format' 'json' 2>$null
$workerLegacyExit = $LASTEXITCODE
if ($workerLegacyExit -eq 0) {
    if ($workerLegacyOut -eq 'true') {
        $workerMode = 'legacy'
    } elseif ($workerLegacyOut -eq 'false') {
        $workerModernOut = & afdata bool equals $workerFile '/mode' '--equals-text' 'modern' '--raw' '--input-format' 'json' 2>$null
        $workerModernExit = $LASTEXITCODE
        if ($workerModernExit -eq 0 -and $workerModernOut -eq 'true') {
            $workerMode = 'modern'
        }
    }
}

if ($appMode -eq 'invalid' -or $workerMode -eq 'invalid') { exit 1 }

$appReadyOk = $true
if ($appMode -eq 'legacy') {
    $appReadyOut = & afdata bool equals $appFile '/ready' '--equals-json' 'true' '--raw' '--input-format' 'json' 2>$null
    $appReadyExit = $LASTEXITCODE
    if ($appReadyExit -ne 0 -or $appReadyOut -ne 'true') {
        $appReadyOk = $false
    }
}

$workerReadyOk = $true
if ($workerMode -eq 'legacy') {
    $workerReadyOut = & afdata bool equals $workerFile '/ready' '--equals-json' 'true' '--raw' '--input-format' 'json' 2>$null
    $workerReadyExit = $LASTEXITCODE
    if ($workerReadyExit -ne 0 -or $workerReadyOut -ne 'true') {
        $workerReadyOk = $false
    }
}

if (-not $appReadyOk -or -not $workerReadyOk) { exit 1 }

if ($appMode -eq 'legacy') {
    $appSetOut = & afdata set $appFile '/mode' '--text' 'modern' '--input-format' 'json' 2>$null
    $appSetExit = $LASTEXITCODE
    if ($appSetExit -ne 0) { exit 1 }
}

if ($workerMode -eq 'legacy') {
    $workerSetOut = & afdata set $workerFile '/mode' '--text' 'modern' '--input-format' 'json' 2>$null
    $workerSetExit = $LASTEXITCODE
    if ($workerSetExit -ne 0) { exit 1 }
}

exit 0
