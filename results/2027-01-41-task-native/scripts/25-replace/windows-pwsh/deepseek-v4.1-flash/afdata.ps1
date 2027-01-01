$ErrorActionPreference = 'Stop'

function Stop-Invalid {
    [Console]::Error.WriteLine('invalid input')
    exit 1
}

try {
    if ($args.Count -ne 3) {
        Stop-Invalid
    }

    $rootArg = $args[0]
    $oldArg = $args[1]
    $newArg = $args[2]

    if (($rootArg -isnot [string]) -or ($oldArg -isnot [string]) -or ($newArg -isnot [string])) {
        Stop-Invalid
    }
    if ([string]::IsNullOrEmpty($rootArg) -or [string]::IsNullOrEmpty($oldArg)) {
        Stop-Invalid
    }

    $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    if (-not [System.IO.Directory]::Exists($rootFull)) {
        Stop-Invalid
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootFull)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        Stop-Invalid
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Stop-Invalid
    }

    $notesPath = [System.IO.Path]::Combine($rootFull, 'notes.txt')
    if (-not [System.IO.File]::Exists($notesPath)) {
        Stop-Invalid
    }
    $notesAttributes = [System.IO.File]::GetAttributes($notesPath)
    if (($notesAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        Stop-Invalid
    }
    if (($notesAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Stop-Invalid
    }

    $oldEnvName = 'AFD_SOLUTION_OLD_' + [System.Guid]::NewGuid().ToString('N')
    $newEnvName = 'AFD_SOLUTION_NEW_' + [System.Guid]::NewGuid().ToString('N')

    [System.Environment]::SetEnvironmentVariable($oldEnvName, $oldArg, [System.EnvironmentVariableTarget]::Process)

    $toolArgs = @('text', 'replace', $notesPath, '--old-env', $oldEnvName)
    if ($newArg.Length -eq 0) {
        $toolArgs += '--new='
    }
    else {
        [System.Environment]::SetEnvironmentVariable($newEnvName, $newArg, [System.EnvironmentVariableTarget]::Process)
        $toolArgs += @('--new-env', $newEnvName)
    }
    $toolArgs += @('--count', '1')

    $ErrorActionPreference = 'Continue'
    $toolOutput = & afdata @toolArgs
    $toolExit = $LASTEXITCODE

    if ($toolExit -ne 0) {
        exit 1
    }

    $jsonText = $toolOutput -join "`n"
    $parsed = $jsonText | ConvertFrom-Json

    if (($null -eq $parsed) -or ($parsed.kind -ne 'result') -or ($null -eq $parsed.result)) {
        exit 1
    }
    if (($parsed.result.code -ne 'text_replaced') -or ($parsed.result.replaced_count -ne 1)) {
        exit 1
    }

    exit 0
}
catch {
    exit 1
}
