$ErrorActionPreference = 'Stop'

try {
    if ($args.Count -lt 1 -or [string]::IsNullOrEmpty([string]$args[0])) {
        throw 'A ROOT directory argument is required.'
    }

    $rootItem = Get-Item -LiteralPath ([string]$args[0]) -Force
    if (-not $rootItem.PSIsContainer) {
        throw 'ROOT must be a directory.'
    }
    $settingsPath = [System.IO.Path]::Combine($rootItem.FullName, 'settings.json')
    $settingsItem = Get-Item -LiteralPath $settingsPath -Force
    if ($settingsItem.PSIsContainer) {
        throw 'settings.json must be a regular file.'
    }

    $enabledResult = & afdata read $settingsPath '/sync/enabled' --raw --require-type boolean
    $afdataExitCode = $LASTEXITCODE
    if ($afdataExitCode -ne 0) {
        throw 'settings.json is invalid or /sync/enabled is missing or not a boolean.'
    }
    if ($enabledResult -isnot [string] -or ($enabledResult -cne 'true' -and $enabledResult -cne 'false')) {
        throw 'afdata returned an unexpected value for /sync/enabled.'
    }
    if ($enabledResult -ceq 'true') {
        exit 0
    }

    $setResult = & afdata set $settingsPath '/sync/enabled' --json true --require-existing --require-type boolean --expect '/sync/enabled' --equals-json false
    $afdataExitCode = $LASTEXITCODE
    if ($afdataExitCode -ne 0) {
        throw 'afdata could not safely update /sync/enabled.'
    }
    $setEventText = [string]::Join("`n", [string[]]$setResult)
    $setEvent = ConvertFrom-Json -InputObject $setEventText -ErrorAction Stop
    if ($null -eq $setEvent -or $setEvent.kind -cne 'result' -or $null -eq $setEvent.result -or $setEvent.result.changed -isnot [bool] -or -not $setEvent.result.changed) {
        throw 'afdata did not confirm the setting update.'
    }
    exit 0
}
catch {
    [System.Console]::Error.WriteLine($PSItem.Exception.Message)
    exit 1
}
