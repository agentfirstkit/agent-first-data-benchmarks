$ErrorActionPreference = 'Stop'

function Stop-InvalidInput {
    param([string]$Message)
    [Console]::Error.WriteLine($Message)
    exit 1
}

if ($null -eq $args -or $args.Count -ne 3) {
    Stop-InvalidInput 'Expected exactly three arguments: ROOT OLD NEW'
}

if (($args[0] -isnot [string]) -or ($args[1] -isnot [string]) -or ($args[2] -isnot [string])) {
    Stop-InvalidInput 'Arguments must be strings'
}

$rootArgument = $args[0]
$oldText = $args[1]
$newText = $args[2]

if ($rootArgument.Length -eq 0) {
    Stop-InvalidInput 'ROOT must be nonempty'
}
if ($oldText.Length -eq 0) {
    Stop-InvalidInput 'OLD must be nonempty'
}
if ($oldText.Contains("`r") -or $oldText.Contains("`n")) {
    Stop-InvalidInput 'OLD must be a single-line string'
}
if ($newText.Contains("`r") -or $newText.Contains("`n")) {
    Stop-InvalidInput 'NEW must be a single-line string'
}

try {
    if ([System.IO.Path]::IsPathRooted($rootArgument)) {
        $rootFullPath = [System.IO.Path]::GetFullPath($rootArgument)
    } else {
        $currentDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
        $combinedPath = [System.IO.Path]::Combine($currentDirectory, $rootArgument)
        $rootFullPath = [System.IO.Path]::GetFullPath($combinedPath)
    }
} catch {
    Stop-InvalidInput ('Invalid ROOT path: ' + $_.Exception.Message)
}

if (-not [System.IO.Directory]::Exists($rootFullPath)) {
    Stop-InvalidInput 'ROOT is not an existing directory'
}

try {
    $rootAttributes = [System.IO.File]::GetAttributes($rootFullPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Stop-InvalidInput 'ROOT must not be a link'
    }
} catch {
    Stop-InvalidInput ('Cannot inspect ROOT: ' + $_.Exception.Message)
}

$noticeFilePath = [System.IO.Path]::Combine($rootFullPath, 'notice.txt')

if (-not [System.IO.File]::Exists($noticeFilePath)) {
    Stop-InvalidInput 'notice.txt is missing'
}

try {
    $noticeAttributes = [System.IO.File]::GetAttributes($noticeFilePath)
    if (($noticeAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
        ($noticeAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        Stop-InvalidInput 'notice.txt must be a regular file'
    }
} catch {
    Stop-InvalidInput ('Cannot inspect notice.txt: ' + $_.Exception.Message)
}

$oldEnvironmentName = $null
$newEnvironmentName = $null
$exitCode = 0

try {
    $oldEnvironmentName = 'AFD_SOLUTION_OLD_' + [Guid]::NewGuid().ToString('N')
    [Environment]::SetEnvironmentVariable($oldEnvironmentName, $oldText, 'Process')

    $afdataArguments = @('text', 'replace', $noticeFilePath, '--old-env', $oldEnvironmentName)

    if ($newText.Length -gt 0) {
        $newEnvironmentName = 'AFD_SOLUTION_NEW_' + [Guid]::NewGuid().ToString('N')
        [Environment]::SetEnvironmentVariable($newEnvironmentName, $newText, 'Process')
        $afdataArguments += @('--new-env', $newEnvironmentName)
    } else {
        $afdataArguments += '--new='
    }

    $afdataArguments += @('--count', '2')

    $replaceOutput = & afdata @afdataArguments
    $replaceExitCode = $LASTEXITCODE

    if ($replaceExitCode -ne 0) {
        $exitCode = $replaceExitCode
    } else {
        if ($null -ne $replaceOutput) {
            Write-Output $replaceOutput
        }
        $exitCode = 0
    }
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    $exitCode = 1
} finally {
    if ($null -ne $oldEnvironmentName) {
        [Environment]::SetEnvironmentVariable($oldEnvironmentName, $null, 'Process')
    }
    if ($null -ne $newEnvironmentName) {
        [Environment]::SetEnvironmentVariable($newEnvironmentName, $null, 'Process')
    }
}

exit $exitCode
