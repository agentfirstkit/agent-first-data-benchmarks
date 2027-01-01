function Stop-WithError([string]$message) {
    [Console]::Error.WriteLine($message)
    exit 1
}

try {
    if ($args.Count -lt 1) {
        Stop-WithError 'Missing ROOT argument.'
    }

    $rootText = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootText)) {
        Stop-WithError 'ROOT must be a directory path.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootText)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        Stop-WithError 'ROOT is not an existing directory.'
    }

    $contextPath = [System.IO.Path]::Combine($rootPath, 'context.json')
    if (-not [System.IO.File]::Exists($contextPath)) {
        Stop-WithError 'Required file context.json is missing.'
    }

    $contextRootCheck = & afdata read $contextPath --raw --require-type object
    $commandStatus = $LASTEXITCODE
    if ($commandStatus -ne 0) {
        Stop-WithError 'context.json must contain a valid JSON object.'
    }

    $profileValue = & afdata read $contextPath '/profile' --raw --require-type string
    $commandStatus = $LASTEXITCODE
    if ($commandStatus -ne 0) {
        Stop-WithError 'context.json must contain a string profile key.'
    }

    if (($profileValue -is [string]) -and ($profileValue -ceq '"hold"')) {
        exit 0
    }

    if (-not ($profileValue -is [string])) {
        Stop-WithError 'context.json profile must be a supported string.'
    }

    if ($profileValue -ceq '"home"') {
        $desiredZone = 'local'
    } elseif ($profileValue -ceq '"away"') {
        $desiredZone = 'edge'
    } else {
        Stop-WithError 'Unsupported profile.'
    }

    $clientPath = [System.IO.Path]::Combine($rootPath, 'client.json')
    if (-not [System.IO.File]::Exists($clientPath)) {
        Stop-WithError 'Required file client.json is missing.'
    }

    $clientRootCheck = & afdata read $clientPath --raw --require-type object
    $commandStatus = $LASTEXITCODE
    if ($commandStatus -ne 0) {
        Stop-WithError 'client.json must contain a valid JSON object.'
    }

    $networkCheck = & afdata read $clientPath '/network' --raw --require-type object
    $commandStatus = $LASTEXITCODE
    if ($commandStatus -ne 0) {
        Stop-WithError 'client.json must contain an object network key.'
    }

    $zoneValue = & afdata read $clientPath '/network/zone' --raw --require-type string
    $commandStatus = $LASTEXITCODE
    if ($commandStatus -ne 0) {
        Stop-WithError 'client.json must contain a string network.zone key.'
    }

    if (($zoneValue -is [string]) -and ($zoneValue -ceq ('"' + $desiredZone + '"'))) {
        exit 0
    }

    $setResult = & afdata set $clientPath '/network/zone' --text $desiredZone --require-existing --require-type string
    $commandStatus = $LASTEXITCODE
    if ($commandStatus -ne 0) {
        Stop-WithError 'Could not update client.json.'
    }

    exit 0
} catch {
    [Console]::Error.WriteLine('Invalid input or operation failed.')
    exit 1
}
