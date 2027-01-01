$ErrorActionPreference = 'Stop'
$scriptExitCode = 1
$tempPath = $null
$backupPath = $null

try {
    if ($args.Count -ne 1) {
        throw 'Exactly one positional ROOT argument is required.'
    }
    if ([string]::IsNullOrEmpty([string]$args[0])) {
        throw 'ROOT must not be empty.'
    }

    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    $rootItem = Get-Item -LiteralPath $rootPath -Force -ErrorAction Stop
    if (-not $rootItem.PSIsContainer -or (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ROOT must be a directory and must not be a link.'
    }

    $configPath = [System.IO.Path]::Combine($rootPath, 'config.json')
    $docsPath = [System.IO.Path]::Combine($rootPath, 'docs')
    $examplePath = [System.IO.Path]::Combine($docsPath, 'quick start.md')

    $configItem = Get-Item -LiteralPath $configPath -Force -ErrorAction Stop
    if ($configItem.PSIsContainer -or (($configItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'config.json must be a regular file and must not be a link.'
    }
    $docsItem = Get-Item -LiteralPath $docsPath -Force -ErrorAction Stop
    if (-not $docsItem.PSIsContainer -or (($docsItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'docs must be a directory and must not be a link.'
    }
    $exampleItem = Get-Item -LiteralPath $examplePath -Force -ErrorAction Stop
    if ($exampleItem.PSIsContainer -or (($exampleItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'docs/quick start.md must be a regular file and must not be a link.'
    }

    $modeResult = & afdata bool equals $configPath /mode --input-format json --max-input-bytes 2147483647 --equals-text=local --raw
    $afdataExitCode = $LASTEXITCODE
    if ($afdataExitCode -ne 0) {
        throw 'afdata could not validate config.json.'
    }
    if (($modeResult -join '') -cne 'true') {
        throw 'config.json top-level mode must be the string "local".'
    }

    $findOutput = & afdata text find $examplePath --text=--color=auto --count 1 --max-input-bytes 2147483647 --output json --output-to stdout
    $afdataExitCode = $LASTEXITCODE
    if ($afdataExitCode -ne 0) {
        throw 'The example must contain exactly one literal --color=auto occurrence and must be valid UTF-8.'
    }
    if ($findOutput.Count -ne 1) {
        throw 'afdata returned an unexpected result while checking the example.'
    }
    $findEvent = ConvertFrom-Json -InputObject ([string]$findOutput) -ErrorAction Stop
    if ($findEvent.kind -cne 'result' -or $null -eq $findEvent.result -or [int]$findEvent.result.match_count -ne 1) {
        throw 'The example must contain exactly one literal --color=auto occurrence.'
    }

    $sourceBytes = [System.IO.File]::ReadAllBytes($examplePath)
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $null = $strictUtf8.GetString($sourceBytes)

    $oldBytes = [System.Text.Encoding]::ASCII.GetBytes('--color=auto')
    $newBytes = [System.Text.Encoding]::ASCII.GetBytes('--color=always')
    $positions = New-Object System.Collections.ArrayList
    $lastPossibleStart = $sourceBytes.Length - $oldBytes.Length
    for ($byteIndex = 0; $byteIndex -le $lastPossibleStart; $byteIndex++) {
        $isMatch = $true
        for ($patternIndex = 0; $patternIndex -lt $oldBytes.Length; $patternIndex++) {
            if ($sourceBytes[$byteIndex + $patternIndex] -ne $oldBytes[$patternIndex]) {
                $isMatch = $false
                break
            }
        }
        if ($isMatch) {
            $null = $positions.Add($byteIndex)
        }
    }
    if ($positions.Count -ne 1) {
        throw 'The example must contain exactly one literal --color=auto occurrence.'
    }

    $replaceAt = [int]$positions[0]
    $outputLength = $sourceBytes.Length - $oldBytes.Length + $newBytes.Length
    $outputBytes = New-Object 'System.Byte[]' $outputLength
    if ($replaceAt -gt 0) {
        [System.Array]::Copy($sourceBytes, 0, $outputBytes, 0, $replaceAt)
    }
    [System.Array]::Copy($newBytes, 0, $outputBytes, $replaceAt, $newBytes.Length)
    $tailStart = $replaceAt + $oldBytes.Length
    $tailLength = $sourceBytes.Length - $tailStart
    if ($tailLength -gt 0) {
        [System.Array]::Copy($sourceBytes, $tailStart, $outputBytes, $replaceAt + $newBytes.Length, $tailLength)
    }

    $tempName = '.quick start.migrate.' + [System.Guid]::NewGuid().ToString('N') + '.tmp'
    $tempCandidatePath = [System.IO.Path]::Combine($docsPath, $tempName)
    $tempStream = [System.IO.File]::Open($tempCandidatePath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    $tempPath = $tempCandidatePath
    try {
        $tempStream.Write($sourceBytes, 0, $sourceBytes.Length)
        $tempStream.Flush($true)
    }
    finally {
        $tempStream.Dispose()
    }

    $replaceOutput = & afdata text replace $tempPath --old=--color=auto --new=--color=always --count 1 --max-input-bytes 2147483647 --max-output-bytes 2147483647 --output json --output-to stdout
    $afdataExitCode = $LASTEXITCODE
    if ($afdataExitCode -ne 0) {
        throw 'afdata could not replace the example in the staged file.'
    }
    if ($replaceOutput.Count -ne 1) {
        throw 'afdata returned an unexpected result while replacing the staged example.'
    }
    $replaceEvent = ConvertFrom-Json -InputObject ([string]$replaceOutput) -ErrorAction Stop
    if ($replaceEvent.kind -cne 'result' -or $null -eq $replaceEvent.result -or $replaceEvent.result.changed -ne $true -or [int]$replaceEvent.result.replaced_count -ne 1) {
        throw 'afdata did not report exactly one staged replacement.'
    }
    $stagedBytes = [System.IO.File]::ReadAllBytes($tempPath)
    if ($stagedBytes.Length -ne $outputBytes.Length) {
        throw 'afdata produced a byte representation that would not preserve the document.'
    }
    for ($compareIndex = 0; $compareIndex -lt $outputBytes.Length; $compareIndex++) {
        if ($stagedBytes[$compareIndex] -ne $outputBytes[$compareIndex]) {
            throw 'afdata produced a byte representation that would not preserve the document.'
        }
    }

    $backupCandidatePath = [System.IO.Path]::Combine($docsPath, '.quick start.migrate.' + [System.Guid]::NewGuid().ToString('N') + '.bak')
    if ([System.IO.File]::Exists($backupCandidatePath)) {
        throw 'Could not reserve a temporary backup name.'
    }
    $backupPath = $backupCandidatePath
    [System.IO.File]::Replace($tempPath, $examplePath, $backupPath)
    $tempPath = $null
    [System.IO.File]::Delete($backupPath)
    $backupPath = $null
    $scriptExitCode = 0
}
catch {
    [System.Console]::Error.WriteLine('solution.ps1: ' + $_.Exception.Message)
}
finally {
    if ($null -ne $tempPath -and [System.IO.File]::Exists($tempPath)) {
        try {
            [System.IO.File]::Delete($tempPath)
        }
        catch {
            [System.Console]::Error.WriteLine('solution.ps1: failed to remove temporary file: ' + $_.Exception.Message)
            $scriptExitCode = 1
        }
    }
    if ($null -ne $backupPath -and [System.IO.File]::Exists($backupPath)) {
        try {
            [System.IO.File]::Delete($backupPath)
        }
        catch {
            [System.Console]::Error.WriteLine('solution.ps1: failed to remove temporary backup: ' + $_.Exception.Message)
            $scriptExitCode = 1
        }
    }
}

exit $scriptExitCode
