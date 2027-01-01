$ErrorActionPreference = 'Stop'

function Invoke-AfdataRawRead {
    param(
        [string]$DocumentPath,
        [string]$Pointer,
        [string]$RequiredType
    )
    $rawValue = & afdata read $DocumentPath $Pointer --raw --require-type $RequiredType
    $afdataStatus = $LASTEXITCODE
    if ($afdataStatus -ne 0) {
        throw "Invalid JSON value at $Pointer in $DocumentPath"
    }
    return [string]$rawValue
}

try {
    if ($args.Count -lt 1) { throw 'ROOT argument is required' }
    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) { throw 'ROOT is not a directory' }

    $releasePath = [System.IO.Path]::Combine($rootPath, 'release.json')
    $authorizedText = Invoke-AfdataRawRead $releasePath '/authorized' 'boolean'
    if ($authorizedText -ceq 'false') {
        exit 0
    }
    if ($authorizedText -cne 'true') { throw 'release.json authorized must be a boolean' }

    $serviceNames = @('app.json', 'worker.json')
    $plannedWrites = New-Object System.Collections.ArrayList
    foreach ($serviceName in $serviceNames) {
        $servicePath = [System.IO.Path]::Combine($rootPath, $serviceName)
        $modeText = Invoke-AfdataRawRead $servicePath '/mode' 'string'
        if (($modeText -cne '"legacy"') -and ($modeText -cne '"modern"')) {
            throw "Invalid top-level mode in $serviceName"
        }
        if ($modeText -ceq '"legacy"') {
            $readyText = Invoke-AfdataRawRead $servicePath '/ready' 'boolean'
            if ($readyText -cne 'true') { throw "Legacy service is not ready: $serviceName" }
            [void]$plannedWrites.Add($servicePath)
        }
    }

    foreach ($plannedPath in $plannedWrites) {
        $setResult = & afdata set ([string]$plannedPath) '/mode' --text modern --require-existing --require-type string
        $setStatus = $LASTEXITCODE
        if ($setStatus -ne 0) {
            throw "Could not update $plannedPath"
        }
    }
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
