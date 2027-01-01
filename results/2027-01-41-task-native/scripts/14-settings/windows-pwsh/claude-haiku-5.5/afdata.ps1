$ErrorActionPreference = 'Stop'

function Exit-Fail([string]$reason) {
    [Console]::Error.WriteLine("error: $reason")
    exit 1
}

# Run afdata with arguments in $cmdArgs; return stdout text (trimmed of nothing) or $null on failure.
function Invoke-Afdata([string[]]$cmdArgs) {
    $out = & afdata @cmdArgs 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    return [string]($out -join "`n")
}

# Read all positional arguments without a param block.
$argList = @($args)
if ($argList.Count -ne 1) { Exit-Fail 'expected exactly one argument: ROOT' }
$rootArg = [string]$argList[0]
if ([string]::IsNullOrEmpty($rootArg)) { Exit-Fail 'ROOT is empty' }

try {
    if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Exit-Fail 'ROOT is not a directory' }
    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Exit-Fail 'ROOT is a link' }
    $rootFull = $rootItem.FullName

    $settingsPath = Join-Path -Path $rootFull -ChildPath 'settings.json'
    if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) { Exit-Fail 'settings.json missing or not a regular file' }
    $settingsItem = Get-Item -LiteralPath $settingsPath -Force
    if (($settingsItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Exit-Fail 'settings.json is a link' }

    # Validate structure with afdata before any change.
    $docType = Invoke-Afdata @('type', $settingsPath, '--raw')
    if ($null -eq $docType) { Exit-Fail 'settings.json is malformed or unreadable' }
    if ($docType -cne 'object') { Exit-Fail 'top-level value is not an object' }

    $syncType = Invoke-Afdata @('type', $settingsPath, '/sync', '--raw')
    if ($null -eq $syncType) { Exit-Fail '/sync missing' }
    if ($syncType -cne 'object') { Exit-Fail '/sync is not an object' }

    $enabledType = Invoke-Afdata @('type', $settingsPath, '/sync/enabled', '--raw')
    if ($null -eq $enabledType) { Exit-Fail '/sync/enabled missing' }
    if ($enabledType -cne 'boolean') { Exit-Fail '/sync/enabled is not a boolean' }

    # Already true: accept unchanged.
    $isTrue = Invoke-Afdata @('bool', 'equals', $settingsPath, '/sync/enabled', '--equals-json', 'true', '--raw')
    if ($null -eq $isTrue) { Exit-Fail 'comparison failed' }
    if ($isTrue -ceq 'true') { exit 0 }
    if ($isTrue -cne 'false') { Exit-Fail 'unexpected comparison answer' }

    # Keep original bytes so a failed verification can be rolled back.
    $originalBytes = [IO.File]::ReadAllBytes($settingsPath)

    $setOut = & afdata set $settingsPath /sync/enabled --json true --require-type boolean --expect /sync/enabled --equals-json false 2>$null
    if ($LASTEXITCODE -ne 0) { Exit-Fail 'afdata set failed; file unchanged' }

    $verify = Invoke-Afdata @('bool', 'equals', $settingsPath, '/sync/enabled', '--equals-json', 'true', '--raw')
    if ($verify -cne 'true') {
        [IO.File]::WriteAllBytes($settingsPath, $originalBytes)
        Exit-Fail 'verification failed; original restored'
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine("error: $($_.Exception.Message)")
    exit 1
}
