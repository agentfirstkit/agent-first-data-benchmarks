$ErrorActionPreference = 'Stop'

function Skip-JsonWhitespace {
    param([string]$SourceText, [int]$StartAt)
    $scanAt = $StartAt
    while ($scanAt -lt $SourceText.Length) {
        $charAt = $SourceText[$scanAt]
        if (($charAt -eq ' ') -or ($charAt -eq "`t") -or ($charAt -eq "`r") -or ($charAt -eq "`n")) {
            $scanAt++
        }
        else {
            break
        }
    }
    return $scanAt
}

function Get-JsonStringTokenEnd {
    param([string]$SourceText, [int]$StartAt)
    if (($StartAt -ge $SourceText.Length) -or ($SourceText[$StartAt] -ne '"')) {
        throw 'Invalid JSON string token.'
    }
    $scanAt = $StartAt + 1
    while ($scanAt -lt $SourceText.Length) {
        $charAt = $SourceText[$scanAt]
        if ($charAt -eq '\') {
            $scanAt += 2
        }
        elseif ($charAt -eq '"') {
            return ($scanAt + 1)
        }
        else {
            $scanAt++
        }
    }
    throw 'Unterminated JSON string token.'
}

function Get-JsonValueEnd {
    param([string]$SourceText, [int]$StartAt)
    $valueAt = Skip-JsonWhitespace $SourceText $StartAt
    if ($valueAt -ge $SourceText.Length) { throw 'Invalid JSON value.' }
    $charAt = $SourceText[$valueAt]

    if ($charAt -eq '"') {
        return (Get-JsonStringTokenEnd $SourceText $valueAt)
    }
    if ($charAt -eq '{') {
        $scanAt = $valueAt + 1
        while ($true) {
            $scanAt = Skip-JsonWhitespace $SourceText $scanAt
            if ($scanAt -ge $SourceText.Length) { throw 'Invalid JSON object.' }
            if ($SourceText[$scanAt] -eq '}') { return ($scanAt + 1) }
            $keyEnd = Get-JsonStringTokenEnd $SourceText $scanAt
            $scanAt = Skip-JsonWhitespace $SourceText $keyEnd
            if (($scanAt -ge $SourceText.Length) -or ($SourceText[$scanAt] -ne ':')) { throw 'Invalid JSON object.' }
            $scanAt = Get-JsonValueEnd $SourceText ($scanAt + 1)
            $scanAt = Skip-JsonWhitespace $SourceText $scanAt
            if ($scanAt -ge $SourceText.Length) { throw 'Invalid JSON object.' }
            if ($SourceText[$scanAt] -eq ',') { $scanAt++; continue }
            if ($SourceText[$scanAt] -eq '}') { return ($scanAt + 1) }
            throw 'Invalid JSON object.'
        }
    }
    if ($charAt -eq '[') {
        $scanAt = $valueAt + 1
        while ($true) {
            $scanAt = Skip-JsonWhitespace $SourceText $scanAt
            if ($scanAt -ge $SourceText.Length) { throw 'Invalid JSON array.' }
            if ($SourceText[$scanAt] -eq ']') { return ($scanAt + 1) }
            $scanAt = Get-JsonValueEnd $SourceText $scanAt
            $scanAt = Skip-JsonWhitespace $SourceText $scanAt
            if ($scanAt -ge $SourceText.Length) { throw 'Invalid JSON array.' }
            if ($SourceText[$scanAt] -eq ',') { $scanAt++; continue }
            if ($SourceText[$scanAt] -eq ']') { return ($scanAt + 1) }
            throw 'Invalid JSON array.'
        }
    }

    $scanAt = $valueAt
    while ($scanAt -lt $SourceText.Length) {
        $charAt = $SourceText[$scanAt]
        if (($charAt -eq ',') -or ($charAt -eq ']') -or ($charAt -eq '}') -or
            ($charAt -eq ' ') -or ($charAt -eq "`t") -or ($charAt -eq "`r") -or ($charAt -eq "`n")) {
            break
        }
        $scanAt++
    }
    if ($scanAt -eq $valueAt) { throw 'Invalid JSON value.' }
    return $scanAt
}

try {
    if ($args.Count -ne 2) { throw 'Expected exactly ROOT and VERSION.' }
    $rootArg = [string]$args[0]
    $versionArg = [string]$args[1]
    if ($versionArg -cnotmatch '\A[0-9]+(?:\.[0-9]+)+\z') {
        throw 'VERSION must be a dotted numeric version.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootArg)
    if (-not [System.IO.Directory]::Exists($rootPath)) { throw 'ROOT must be an existing directory.' }
    $rootInfo = [System.IO.DirectoryInfo]::new($rootPath)
    if (($rootInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'ROOT must not be a link.' }

    $packagePath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootPath, 'package.json'))
    if (-not [System.IO.File]::Exists($packagePath)) { throw 'package.json must be an existing regular file.' }
    $packageInfo = [System.IO.FileInfo]::new($packagePath)
    if (($packageInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'package.json must not be a link.' }

    $privateResult = & afdata read $packagePath '/private' --require-type boolean --raw
    $afdataStatus = $LASTEXITCODE
    if ($afdataStatus -ne 0) { throw 'afdata could not validate package.json private.' }
    if ([string]$privateResult -cne 'true') { throw 'package.json top-level private must be true.' }

    $versionResult = & afdata read $packagePath '/version' --require-type string --raw --to json
    $afdataStatus = $LASTEXITCODE
    if ($afdataStatus -ne 0) { throw 'afdata could not validate package.json version.' }
    $afVersionValue = ConvertFrom-Json -InputObject ([string]$versionResult) -ErrorAction Stop
    if ($afVersionValue -isnot [string]) { throw 'package.json top-level version must be a string.' }

    $originalBytes = [System.IO.File]::ReadAllBytes($packagePath)
    $hasBom = ($originalBytes.Length -ge 3 -and $originalBytes[0] -eq 0xEF -and $originalBytes[1] -eq 0xBB -and $originalBytes[2] -eq 0xBF)
    $utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)
    if ($hasBom) {
        $jsonText = $utf8Strict.GetString($originalBytes, 3, $originalBytes.Length - 3)
    }
    else {
        $jsonText = $utf8Strict.GetString($originalBytes)
    }

    $scanAt = Skip-JsonWhitespace $jsonText 0
    if (($scanAt -ge $jsonText.Length) -or ($jsonText[$scanAt] -ne '{')) { throw 'package.json root must be an object.' }
    $scanAt++
    $versionStart = -1
    $versionEnd = -1
    $sourceVersion = $null
    while ($true) {
        $scanAt = Skip-JsonWhitespace $jsonText $scanAt
        if ($scanAt -ge $jsonText.Length) { throw 'Invalid package.json object.' }
        if ($jsonText[$scanAt] -eq '}') { break }

        $keyStart = $scanAt
        $keyEnd = Get-JsonStringTokenEnd $jsonText $keyStart
        $keyToken = $jsonText.Substring($keyStart, $keyEnd - $keyStart)
        $decodedKeys = ConvertFrom-Json -InputObject ('[' + $keyToken + ']') -ErrorAction Stop
        if (($decodedKeys -isnot [array]) -or ($decodedKeys.Count -ne 1) -or ($decodedKeys[0] -isnot [string])) { throw 'Invalid package.json property name.' }
        $decodedName = [string]$decodedKeys[0]

        $scanAt = Skip-JsonWhitespace $jsonText $keyEnd
        if (($scanAt -ge $jsonText.Length) -or ($jsonText[$scanAt] -ne ':')) { throw 'Invalid package.json object.' }
        $scanAt = Skip-JsonWhitespace $jsonText ($scanAt + 1)
        $valueStart = $scanAt
        $valueEnd = Get-JsonValueEnd $jsonText $valueStart
        if ([string]::Equals($decodedName, 'version', [System.StringComparison]::Ordinal)) {
            if (($valueStart -ge $jsonText.Length) -or ($jsonText[$valueStart] -ne '"')) { throw 'package.json top-level version must be a string.' }
            $versionStart = $valueStart
            $versionEnd = Get-JsonStringTokenEnd $jsonText $valueStart
            $sourceToken = $jsonText.Substring($versionStart, $versionEnd - $versionStart)
            $sourceValues = ConvertFrom-Json -InputObject ('[' + $sourceToken + ']') -ErrorAction Stop
            if (($sourceValues -isnot [array]) -or ($sourceValues.Count -ne 1) -or ($sourceValues[0] -isnot [string])) { throw 'package.json top-level version must be a string.' }
            $sourceVersion = [string]$sourceValues[0]
        }
        $scanAt = Skip-JsonWhitespace $jsonText $valueEnd
        if ($scanAt -ge $jsonText.Length) { throw 'Invalid package.json object.' }
        if ($jsonText[$scanAt] -eq ',') { $scanAt++; continue }
        if ($jsonText[$scanAt] -eq '}') { break }
        throw 'Invalid package.json object.'
    }
    if ($versionStart -lt 0) { throw 'package.json must have a top-level version property.' }
    if (-not [string]::Equals($sourceVersion, [string]$afVersionValue, [System.StringComparison]::Ordinal)) {
        throw 'Could not reconcile the package.json version value.'
    }

    $envName = 'AFDATA_VERSION_JSON'
    $hadPreviousEnvValue = Test-Path ('Env:' + $envName)
    $previousEnvValue = [System.Environment]::GetEnvironmentVariable($envName, 'Process')
    [System.Environment]::SetEnvironmentVariable($envName, ('"' + $versionArg + '"'), 'Process')
    try {
        $setResult = & afdata set $packagePath '/version' --json-env $envName --require-type string --expect /private --equals-json true
        $afdataStatus = $LASTEXITCODE
    }
    finally {
        if ($hadPreviousEnvValue) {
            [System.Environment]::SetEnvironmentVariable($envName, $previousEnvValue, 'Process')
        }
        else {
            [System.Environment]::SetEnvironmentVariable($envName, $null, 'Process')
        }
    }
    if ($afdataStatus -ne 0) { throw 'afdata could not update package.json.' }
    $setEvent = ConvertFrom-Json -InputObject ([string]$setResult) -ErrorAction Stop
    if (($setEvent.kind -cne 'result') -or ($setEvent.result.code -cne 'document_set') -or
        ($setEvent.result.path -cne '/version') -or ($setEvent.result.file -cne $packagePath)) {
        throw 'afdata returned an unexpected package.json update result.'
    }
    $expectedChanged = -not [string]::Equals($sourceVersion, $versionArg, [System.StringComparison]::Ordinal)
    if ([bool]$setEvent.result.changed -ne $expectedChanged) { throw 'afdata reported an unexpected update state.' }
    exit 0
}
catch {
    [System.Console]::Error.WriteLine('Input validation or update failed.')
    exit 1
}
