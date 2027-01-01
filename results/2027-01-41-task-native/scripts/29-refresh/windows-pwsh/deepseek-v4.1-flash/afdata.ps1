$ErrorActionPreference = 'Stop'

if ($args.Count -lt 1) { exit 1 }

$rootArgument = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArgument)) { exit 1 }

try {
    $currentDirectory = (Get-Location).ProviderPath
    if ([System.IO.Path]::IsPathRooted($rootArgument)) {
        $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    } else {
        $combinedRoot = [System.IO.Path]::Combine($currentDirectory, $rootArgument)
        $rootPath = [System.IO.Path]::GetFullPath($combinedRoot)
    }
    $settingsPath = [System.IO.Path]::Combine($rootPath, 'settings.json')
    $jobsPath = [System.IO.Path]::Combine($rootPath, 'jobs')
    $reportPath = [System.IO.Path]::Combine($rootPath, 'failed.json')
} catch {
    exit 1
}

$enabledCapture = & afdata read $settingsPath '/enabled' '--require-type' 'boolean' '--raw'
$settingsStatus = $LASTEXITCODE
if ($settingsStatus -ne 0) { exit 1 }

$enabledText = (@($enabledCapture) | ForEach-Object { [string]$_ }) -join ''
$enabledText = $enabledText.Trim()
if ($enabledText -ceq 'false') { exit 0 }
if ($enabledText -cne 'true') { exit 1 }

& afdata query '--directory' $jobsPath '--suffix' '.json' '--require' '/failed' '--type' 'boolean' '--require' '/name' '--type' 'nonempty-string' '--where' '/failed' '--equals-json' 'true' '--select' '/name' '--sort' '--output-file' $reportPath '--replace'
$reportStatus = $LASTEXITCODE
if ($reportStatus -ne 0) { exit 1 }

exit 0
