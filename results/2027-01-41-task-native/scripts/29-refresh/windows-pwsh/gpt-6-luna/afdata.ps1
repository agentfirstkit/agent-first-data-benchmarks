$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$oldConsoleEncoding = [Console]::OutputEncoding
$tempPath = $null
$backupPath = $null
$failedRun = $false

try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

    if ($args.Count -ne 1) {
        throw 'Expected exactly one positional argument: ROOT.'
    }
    $rootArgument = [string]$args[0]
    if ($rootArgument.Length -eq 0) {
        throw 'ROOT must not be empty.'
    }
    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must be an existing directory.'
    }

    $settingsPath = [System.IO.Path]::Combine($rootPath, 'settings.json')
    if (-not [System.IO.File]::Exists($settingsPath)) {
        throw 'Missing settings.json.'
    }
    $settingsTypeOutput = & afdata type $settingsPath --raw --max-input-bytes 2147483647
    $afdataStatus = $LASTEXITCODE
    if ($afdataStatus -ne 0) {
        throw 'settings.json must be valid JSON.'
    }
    $settingsType = [string]::Join('', [string[]]$settingsTypeOutput)
    if ($settingsType -cne 'object') {
        throw 'settings.json must be a JSON object.'
    }

    $enabledOutput = & afdata read $settingsPath /enabled --raw --require-type boolean --max-input-bytes 2147483647
    $afdataStatus = $LASTEXITCODE
    if ($afdataStatus -ne 0) {
        throw 'settings.json must contain a boolean enabled field.'
    }
    $enabledText = [string]::Join('', [string[]]$enabledOutput)
    if ($enabledText -ceq 'false') {
        exit 0
    }
    if ($enabledText -cne 'true') {
        throw 'settings.json must contain a boolean enabled field.'
    }

    $jobsPath = [System.IO.Path]::Combine($rootPath, 'jobs')
    if (-not [System.IO.Directory]::Exists($jobsPath)) {
        throw 'Missing jobs directory.'
    }
    $jobListOutput = & afdata file list $jobsPath --suffix .json --raw
    $afdataStatus = $LASTEXITCODE
    if ($afdataStatus -ne 0) {
        throw 'Could not list jobs directory.'
    }
    $jobListJson = [string]::Join([Environment]::NewLine, [string[]]$jobListOutput)
    try {
        $jobPaths = ConvertFrom-Json -InputObject $jobListJson -ErrorAction Stop
    }
    catch {
        throw 'Could not interpret jobs directory listing.'
    }

    $failedNames = New-Object 'System.Collections.Generic.List[string]'
    foreach ($jobPath in $jobPaths) {
        if ($jobPath -isnot [string]) {
            throw 'Invalid jobs directory listing.'
        }

        $jobTypeOutput = & afdata type $jobPath --raw --max-input-bytes 2147483647
        $afdataStatus = $LASTEXITCODE
        if ($afdataStatus -ne 0) {
            throw ('Job file is not valid JSON: ' + $jobPath)
        }
        $jobType = [string]::Join('', [string[]]$jobTypeOutput)
        if ($jobType -cne 'object') {
            throw ('Job file must be a JSON object: ' + $jobPath)
        }

        $failedOutput = & afdata read $jobPath /failed --raw --require-type boolean --max-input-bytes 2147483647
        $afdataStatus = $LASTEXITCODE
        if ($afdataStatus -ne 0) {
            throw ('Job must contain a boolean failed field: ' + $jobPath)
        }
        $failedText = [string]::Join('', [string[]]$failedOutput)
        if (($failedText -cne 'true') -and ($failedText -cne 'false')) {
            throw ('Job must contain a boolean failed field: ' + $jobPath)
        }

        $nameOutput = & afdata read $jobPath /name --raw --require-type string --max-input-bytes 2147483647
        $afdataStatus = $LASTEXITCODE
        if ($afdataStatus -ne 0) {
            throw ('Job must contain a string name: ' + $jobPath)
        }
        $nameJson = [string]::Join([Environment]::NewLine, [string[]]$nameOutput)
        try {
            $nameValue = ConvertFrom-Json -InputObject $nameJson -ErrorAction Stop
        }
        catch {
            throw ('Could not decode job name: ' + $jobPath)
        }
        if (($nameValue -isnot [string]) -or ($nameValue.Length -eq 0)) {
            throw ('Job name must be a nonempty string: ' + $jobPath)
        }
        if ($failedText -ceq 'true') {
            [void]$failedNames.Add($nameValue)
        }
    }

    # Stable bottom-up merge sort by Unicode scalar values, preserving duplicates.
    $sortedNames = [string[]]$failedNames.ToArray()
    $nameCount = $sortedNames.Length
    if ($nameCount -gt 1) {
        $mergeBuffer = [string[]]::new($nameCount)
        $runWidth = 1
        while ($runWidth -lt $nameCount) {
            $runStart = 0
            while ($runStart -lt $nameCount) {
                $leftIndex = $runStart
                $leftEnd = [Math]::Min($runStart + $runWidth, $nameCount)
                $rightIndex = $leftEnd
                $rightEnd = [Math]::Min($leftEnd + $runWidth, $nameCount)
                $writeIndex = $runStart

                while (($leftIndex -lt $leftEnd) -and ($rightIndex -lt $rightEnd)) {
                    $leftText = $sortedNames[$leftIndex]
                    $rightText = $sortedNames[$rightIndex]
                    $leftOffset = 0
                    $rightOffset = 0
                    $comparison = 0
                    while (($leftOffset -lt $leftText.Length) -and ($rightOffset -lt $rightText.Length)) {
                        $leftUnit = [int][char]$leftText[$leftOffset]
                        if (($leftUnit -ge 0xD800) -and ($leftUnit -le 0xDBFF)) {
                            if (($leftOffset + 1 -ge $leftText.Length) -or ([int][char]$leftText[$leftOffset + 1] -lt 0xDC00) -or ([int][char]$leftText[$leftOffset + 1] -gt 0xDFFF)) {
                                throw 'A job name contains an invalid Unicode surrogate.'
                            }
                            $leftScalar = 0x10000 + (($leftUnit - 0xD800) * 0x400) + ([int][char]$leftText[$leftOffset + 1] - 0xDC00)
                            $leftOffset += 2
                        }
                        elseif (($leftUnit -ge 0xDC00) -and ($leftUnit -le 0xDFFF)) {
                            throw 'A job name contains an invalid Unicode surrogate.'
                        }
                        else {
                            $leftScalar = $leftUnit
                            $leftOffset++
                        }

                        $rightUnit = [int][char]$rightText[$rightOffset]
                        if (($rightUnit -ge 0xD800) -and ($rightUnit -le 0xDBFF)) {
                            if (($rightOffset + 1 -ge $rightText.Length) -or ([int][char]$rightText[$rightOffset + 1] -lt 0xDC00) -or ([int][char]$rightText[$rightOffset + 1] -gt 0xDFFF)) {
                                throw 'A job name contains an invalid Unicode surrogate.'
                            }
                            $rightScalar = 0x10000 + (($rightUnit - 0xD800) * 0x400) + ([int][char]$rightText[$rightOffset + 1] - 0xDC00)
                            $rightOffset += 2
                        }
                        elseif (($rightUnit -ge 0xDC00) -and ($rightUnit -le 0xDFFF)) {
                            throw 'A job name contains an invalid Unicode surrogate.'
                        }
                        else {
                            $rightScalar = $rightUnit
                            $rightOffset++
                        }

                        if ($leftScalar -lt $rightScalar) {
                            $comparison = -1
                            break
                        }
                        if ($leftScalar -gt $rightScalar) {
                            $comparison = 1
                            break
                        }
                    }
                    if ($comparison -eq 0) {
                        if (($leftOffset -eq $leftText.Length) -and ($rightOffset -lt $rightText.Length)) {
                            $comparison = -1
                        }
                        elseif (($rightOffset -eq $rightText.Length) -and ($leftOffset -lt $leftText.Length)) {
                            $comparison = 1
                        }
                    }

                    if ($comparison -le 0) {
                        $mergeBuffer[$writeIndex] = $leftText
                        $leftIndex++
                    }
                    else {
                        $mergeBuffer[$writeIndex] = $rightText
                        $rightIndex++
                    }
                    $writeIndex++
                }
                while ($leftIndex -lt $leftEnd) {
                    $mergeBuffer[$writeIndex] = $sortedNames[$leftIndex]
                    $leftIndex++
                    $writeIndex++
                }
                while ($rightIndex -lt $rightEnd) {
                    $mergeBuffer[$writeIndex] = $sortedNames[$rightIndex]
                    $rightIndex++
                    $writeIndex++
                }
                $runStart = $rightEnd
            }
            $swapArray = $sortedNames
            $sortedNames = $mergeBuffer
            $mergeBuffer = $swapArray
            $runWidth *= 2
        }
    }

    $reportJson = ConvertTo-Json -InputObject $sortedNames -Compress
    $reportPath = [System.IO.Path]::Combine($rootPath, 'failed.json')
    if ([System.IO.Directory]::Exists($reportPath)) {
        throw 'failed.json exists but is not a regular file.'
    }
    $reportExists = [System.IO.File]::Exists($reportPath)
    if ($reportExists) {
        $reportAttributes = [System.IO.File]::GetAttributes($reportPath)
        if (($reportAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'failed.json must not be a link.'
        }
    }

    $transactionId = [Guid]::NewGuid().ToString('N')
    $tempPath = [System.IO.Path]::Combine($rootPath, ('.failed-' + $transactionId + '.tmp'))
    $backupPath = [System.IO.Path]::Combine($rootPath, ('.failed-' + $transactionId + '.bak'))
    $utf8WithoutBom = New-Object System.Text.UTF8Encoding($false)
    $reportBytes = $utf8WithoutBom.GetBytes($reportJson)
    $tempStream = New-Object System.IO.FileStream($tempPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $tempStream.Write($reportBytes, 0, $reportBytes.Length)
        $tempStream.Flush($true)
    }
    finally {
        $tempStream.Dispose()
    }

    if ($reportExists) {
        [System.IO.File]::Replace($tempPath, $reportPath, $backupPath)
        try {
            [System.IO.File]::Delete($backupPath)
            $tempPath = $null
            $backupPath = $null
        }
        catch {
            # Restore the old report before reporting a cleanup failure.
            [System.IO.File]::Replace($backupPath, $reportPath, $tempPath)
            $backupPath = $null
            throw 'Could not remove the temporary backup after publishing failed.json.'
        }
    }
    else {
        [System.IO.File]::Move($tempPath, $reportPath)
        $tempPath = $null
        $backupPath = $null
    }
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    $failedRun = $true
}
finally {
    foreach ($cleanupPath in @($tempPath, $backupPath)) {
        if ($null -ne $cleanupPath) {
            try {
                if ([System.IO.File]::Exists($cleanupPath)) {
                    [System.IO.File]::Delete($cleanupPath)
                }
            }
            catch {
                [Console]::Error.WriteLine('Could not remove a temporary report file.')
                $failedRun = $true
            }
        }
    }
    [Console]::OutputEncoding = $oldConsoleEncoding
}

if ($failedRun) {
    exit 1
}
exit 0
