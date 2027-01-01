$allArgs = @($args)
if ($allArgs.Count -ne 1) { exit 1 }
$rootArg = $allArgs[0]
if ($null -eq $rootArg) { exit 1 }

try {
    $baseLocation = (Get-Location).ProviderPath
    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootPath = [System.IO.Path]::GetFullPath($rootArg)
    } else {
        $rootPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($baseLocation, $rootArg))
    }
} catch {
    exit 1
}

$policyPath = [System.IO.Path]::Combine($rootPath, 'policy.json')
$enabledValue = & afdata bool equals $policyPath /enabled --equals-json true --raw
$enabledCode = $LASTEXITCODE
if ($enabledCode -ne 0) { exit $enabledCode }
if (-not ($enabledValue -is [string])) { exit 1 }
if ($enabledValue -ceq 'false') { exit 0 }
if ($enabledValue -cne 'true') { exit 1 }

$primaryHealthPath = [System.IO.Path]::Combine($rootPath, 'primary.json')
$primaryHealth = & afdata bool equals $primaryHealthPath /healthy --equals-json true --raw
$primaryCode = $LASTEXITCODE
if ($primaryCode -ne 0) { exit $primaryCode }
if (-not ($primaryHealth -is [string])) { exit 1 }

if ($primaryHealth -ceq 'true') {
    $selectedDirectory = [System.IO.Path]::Combine($rootPath, 'primary')
} elseif ($primaryHealth -ceq 'false') {
    $backupHealthPath = [System.IO.Path]::Combine($rootPath, 'backup.json')
    $backupHealth = & afdata bool equals $backupHealthPath /healthy --equals-json true --raw
    $backupCode = $LASTEXITCODE
    if ($backupCode -ne 0) { exit $backupCode }
    if (-not ($backupHealth -is [string])) { exit 1 }
    if ($backupHealth -ceq 'true') {
        $selectedDirectory = [System.IO.Path]::Combine($rootPath, 'backup')
    } else {
        exit 1
    }
} else {
    exit 1
}

$null = & afdata query --directory $selectedDirectory --suffix .json --require /live --type boolean --require /name --type nonempty-string --select /name --raw
$validationCode = $LASTEXITCODE
if ($validationCode -ne 0) { exit $validationCode }

$routesPath = [System.IO.Path]::Combine($rootPath, 'routes.json')
$null = & afdata query --directory $selectedDirectory --suffix .json --where /live --equals-json true --select /name --sort --unique --to json --output-file $routesPath --replace
$publishCode = $LASTEXITCODE
if ($publishCode -ne 0) { exit $publishCode }

exit 0
