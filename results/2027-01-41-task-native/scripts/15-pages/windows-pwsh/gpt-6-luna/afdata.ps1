$ErrorActionPreference = 'Stop'
$temporaryPaths = New-Object 'System.Collections.Generic.List[string]'
$exitStatus = 0

try {
    if ($args.Count -lt 1) {
        throw 'ROOT is required.'
    }

    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must be an existing directory.'
    }
    $rootInfo = New-Object System.IO.DirectoryInfo($rootPath)
    if (($rootInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $feedPath = [System.IO.Path]::Combine($rootPath, 'feed.jsonl')
    $outputPath = [System.IO.Path]::Combine($rootPath, 'names.json')
    if (-not [System.IO.File]::Exists($feedPath)) {
        throw 'feed.jsonl must be an existing regular file.'
    }
    $feedInfo = New-Object System.IO.FileInfo($feedPath)
    if (($feedInfo.Attributes -band ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::ReparsePoint)) -ne 0) {
        throw 'feed.jsonl must be a regular file without links.'
    }
    if ([System.IO.Directory]::Exists($outputPath)) {
        throw 'names.json must not be a directory.'
    }
    if ([System.IO.File]::Exists($outputPath)) {
        $outputInfo = New-Object System.IO.FileInfo($outputPath)
        if (($outputInfo.Attributes -band ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::ReparsePoint)) -ne 0) {
            throw 'names.json must be a regular file without links.'
        }
    }

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $feedBytes = [System.IO.File]::ReadAllBytes($feedPath)
    if ($feedBytes.Length -eq 0) {
        throw 'feed.jsonl is empty.'
    }
    $null = $strictUtf8.GetString($feedBytes)

    $afdataCommand = Get-Command afdata -CommandType Application -ErrorAction Stop
    $afdataPath = $afdataCommand.Source
    $temporaryId = [System.Guid]::NewGuid().ToString('N')
    $stdoutPath = [System.IO.Path]::Combine($rootPath, '.solution-' + $temporaryId + '.stdout')
    $stderrPath = [System.IO.Path]::Combine($rootPath, '.solution-' + $temporaryId + '.stderr')
    $temporaryPaths.Add($stdoutPath)
    $temporaryPaths.Add($stderrPath)

    $argumentValues = @(
        'query', '--from-events', $feedPath, '--uncounted-events',
        '--items', '/rows',
        '--require', '/active', '--type', 'boolean',
        '--require', '/name', '--type', 'nonempty-string',
        '--where', '/active', '--equals-json', 'true',
        '--select', '/name', '--unique', '--sort',
        '--raw', '--to', 'json'
    )
    $quotedArguments = @($argumentValues | ForEach-Object { '"' + ([string]$_).Replace('"', '\"') + '"' })
    $afdataProcess = Start-Process -FilePath $afdataPath -ArgumentList $quotedArguments -Wait -PassThru -NoNewWindow -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath -ErrorAction Stop
    $afdataExitCode = $afdataProcess.ExitCode
    if ($afdataExitCode -ne 0) {
        throw ('afdata rejected the feed (exit code ' + $afdataExitCode + ').')
    }

    $resultBytes = [System.IO.File]::ReadAllBytes($stdoutPath)
    $null = $strictUtf8.GetString($resultBytes)
    $resultText = $strictUtf8.GetString($resultBytes).Trim()
    if ($resultText.Length -lt 2 -or $resultText[0] -ne '[' -or $resultText[$resultText.Length - 1] -ne ']') {
        throw 'afdata did not return a JSON array.'
    }
    $parsedValues = ConvertFrom-Json -InputObject $resultText -ErrorAction Stop
    foreach ($parsedValue in $parsedValues) {
        if ($parsedValue -isnot [string] -or $parsedValue.Length -eq 0) {
            throw 'afdata returned an invalid name.'
        }
    }

    foreach ($temporaryPath in $temporaryPaths) {
        if ([System.IO.File]::Exists($temporaryPath)) {
            [System.IO.File]::Delete($temporaryPath)
        }
    }
    $temporaryPaths.Clear()

    $stageId = [System.Guid]::NewGuid().ToString('N')
    $stagePath = [System.IO.Path]::Combine($rootPath, '.solution-' + $stageId + '.stage')
    $temporaryPaths.Add($stagePath)
    [System.IO.File]::WriteAllBytes($stagePath, $resultBytes)

    if ([System.IO.File]::Exists($outputPath)) {
        $backupPath = [System.IO.Path]::Combine($rootPath, '.solution-' + $stageId + '.backup')
        $temporaryPaths.Add($backupPath)
        [System.IO.File]::Replace($stagePath, $outputPath, $backupPath)
        [System.IO.File]::Delete($backupPath)
    }
    else {
        [System.IO.File]::Move($stagePath, $outputPath)
    }
    $temporaryPaths.Clear()
}
catch {
    $exitStatus = 1
    [System.Console]::Error.WriteLine($_.Exception.Message)
}
finally {
    foreach ($temporaryPath in $temporaryPaths) {
        try {
            if ([System.IO.File]::Exists($temporaryPath)) {
                [System.IO.File]::Delete($temporaryPath)
            }
        }
        catch {
            $exitStatus = 1
            [System.Console]::Error.WriteLine('Could not remove temporary file: ' + $temporaryPath)
        }
    }
}

exit $exitStatus
