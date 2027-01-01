$ErrorActionPreference = 'Stop'

$oldEnvironmentName = 'AFDATA_SOLUTION_OLD_TEXT'
$previousOldEnvironmentValue = [Environment]::GetEnvironmentVariable($oldEnvironmentName, 'Process')
$previousNewEnvironmentValue = [Environment]::GetEnvironmentVariable('AFDATA_SOLUTION_NEW_TEXT', 'Process')

try {
    if ($args.Count -ne 3) {
        throw 'Expected exactly three positional arguments: ROOT OLD NEW.'
    }

    $rootArgument = [string]$args[0]
    $oldText = [string]$args[1]
    $newText = [string]$args[2]

    if ($rootArgument.Length -eq 0) {
        throw 'ROOT must not be empty.'
    }
    if ($oldText.Length -eq 0) {
        throw 'OLD must not be empty.'
    }

    $lineBreakCharacters = [char[]]@(13, 10, 133, 8232, 8233)
    if ($oldText.IndexOfAny($lineBreakCharacters) -ge 0 -or
        $newText.IndexOfAny($lineBreakCharacters) -ge 0) {
        throw 'OLD and NEW must each be a single-line string.'
    }

    $rootPath = [IO.Path]::GetFullPath($rootArgument)
    if (-not [IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must name an existing directory.'
    }
    $rootAttributes = [IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [IO.FileAttributes]::Directory) -eq 0 -or
        ($rootAttributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must be a regular directory, not a link.'
    }

    $noticePath = [IO.Path]::GetFullPath([IO.Path]::Combine($rootPath, 'notice.txt'))
    if (-not [IO.File]::Exists($noticePath)) {
        throw 'notice.txt is missing or is not a regular file.'
    }
    $noticeAttributes = [IO.File]::GetAttributes($noticePath)
    if (($noticeAttributes -band [IO.FileAttributes]::Directory) -ne 0 -or
        ($noticeAttributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'notice.txt must be a regular file, not a link.'
    }

    [Environment]::SetEnvironmentVariable($oldEnvironmentName, $oldText, 'Process')
    if ($newText.Length -eq 0) {
        $afdataOutput = & afdata text replace $noticePath --old-env $oldEnvironmentName --new= --count 2 --output json --output-to stdout
        $afdataExitCode = $LASTEXITCODE
    }
    else {
        [Environment]::SetEnvironmentVariable('AFDATA_SOLUTION_NEW_TEXT', $newText, 'Process')
        $afdataOutput = & afdata text replace $noticePath --old-env $oldEnvironmentName --new-env AFDATA_SOLUTION_NEW_TEXT --count 2 --output json --output-to stdout
        $afdataExitCode = $LASTEXITCODE
        [Environment]::SetEnvironmentVariable('AFDATA_SOLUTION_NEW_TEXT', $null, 'Process')
    }

    if ($afdataExitCode -ne 0) {
        throw 'afdata rejected the replacement; the file was not changed.'
    }

    $afdataEventText = [string]::Join("`n", [string[]]$afdataOutput)
    $afdataEvent = ConvertFrom-Json -InputObject $afdataEventText -ErrorAction Stop
    if ($afdataEvent.kind -ne 'result' -or
        $afdataEvent.result.code -ne 'text_replaced' -or
        $afdataEvent.result.changed -ne $true -or
        $afdataEvent.result.replaced_count -ne 2) {
        throw 'afdata did not report the required two-match replacement.'
    }

    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
finally {
    [Environment]::SetEnvironmentVariable($oldEnvironmentName, $previousOldEnvironmentValue, 'Process')
    [Environment]::SetEnvironmentVariable('AFDATA_SOLUTION_NEW_TEXT', $previousNewEnvironmentValue, 'Process')
}
