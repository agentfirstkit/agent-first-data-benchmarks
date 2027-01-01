$ErrorActionPreference = 'Stop'

function ConvertTo-WindowsCommandArgument([string]$Value) {
    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append([char]'"')
    $slashCount = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq [char]'\') {
            $slashCount++
        }
        elseif ($character -eq [char]'"') {
            [void]$builder.Append([char]'\', (2 * $slashCount) + 1)
            [void]$builder.Append([char]'"')
            $slashCount = 0
        }
        else {
            if ($slashCount -gt 0) {
                [void]$builder.Append([char]'\', $slashCount)
                $slashCount = 0
            }
            [void]$builder.Append($character)
        }
    }
    if ($slashCount -gt 0) {
        [void]$builder.Append([char]'\', 2 * $slashCount)
    }
    [void]$builder.Append([char]'"')
    return $builder.ToString()
}

try {
    if ($args.Count -ne 3) {
        throw 'Expected ROOT OLD NEW.'
    }

    $rootArgument = [string]$args[0]
    $oldText = [string]$args[1]
    $newText = [string]$args[2]
    if ([string]::IsNullOrEmpty($rootArgument) -or [string]::IsNullOrEmpty($oldText)) {
        throw 'ROOT and OLD must be nonempty.'
    }

    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    # Reject unpaired UTF-16 surrogates; they cannot be passed as valid UTF-8 text.
    $oldBytes = $utf8Strict.GetBytes($oldText)
    $newBytes = $utf8Strict.GetBytes($newText)

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT is not a directory.'
    }
    $rootInfo = New-Object System.IO.DirectoryInfo($rootPath)
    if (($rootInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $targetPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootPath, 'message.txt'))
    $rootPrefix = $rootPath.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar
    if (-not $targetPath.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw 'Target is outside ROOT.'
    }
    if (-not [System.IO.File]::Exists($targetPath)) {
        throw 'message.txt is not a regular file.'
    }
    $targetInfo = New-Object System.IO.FileInfo($targetPath)
    if (($targetInfo.Attributes -band ([System.IO.FileAttributes]::ReparsePoint -bor [System.IO.FileAttributes]::Directory)) -ne 0) {
        throw 'message.txt must be a regular file, not a link.'
    }

    $originalBytes = [System.IO.File]::ReadAllBytes($targetPath)
    $originalText = $utf8Strict.GetString($originalBytes)

    $matchCount = 0
    $searchFrom = 0
    $firstMatchIndex = -1
    while ($searchFrom -le $originalText.Length - $oldText.Length) {
        $foundIndex = $originalText.IndexOf($oldText, $searchFrom, [System.StringComparison]::Ordinal)
        if ($foundIndex -lt 0) {
            break
        }
        if ($matchCount -eq 0) {
            $firstMatchIndex = $foundIndex
        }
        $matchCount++
        $searchFrom = $foundIndex + $oldText.Length
    }
    if ($matchCount -ne 1) {
        throw 'OLD must have exactly one nonoverlapping match.'
    }

    $byteOffset = $utf8Strict.GetByteCount($originalText.Substring(0, $firstMatchIndex))
    $outputLength = [long]$originalBytes.Length - [long]$oldBytes.Length + [long]$newBytes.Length
    if ($outputLength -lt 0 -or $outputLength -gt [int]::MaxValue) {
        throw 'Result is too large.'
    }
    $expectedStream = New-Object System.IO.MemoryStream
    try {
        $expectedStream.Write($originalBytes, 0, $byteOffset)
        $expectedStream.Write($newBytes, 0, $newBytes.Length)
        $suffixOffset = $byteOffset + $oldBytes.Length
        $suffixLength = $originalBytes.Length - $suffixOffset
        $expectedStream.Write($originalBytes, $suffixOffset, $suffixLength)
        $expectedBytes = $expectedStream.ToArray()
    }
    finally {
        $expectedStream.Dispose()
    }

    $inputLimit = [Math]::Max(1L, ([long]$originalBytes.Length + [long]$oldBytes.Length + [long]$newBytes.Length))
    $outputLimit = [Math]::Max(1, [int]$outputLength)
    $afdataApplication = Get-Command afdata -CommandType Application
    $oldEnvironmentName = 'AFDATA_OLD_' + [Guid]::NewGuid().ToString('N')
    $newEnvironmentName = 'AFDATA_NEW_' + [Guid]::NewGuid().ToString('N')
    $toolArguments = @(
        'text', 'replace', $targetPath, '--old-env', $oldEnvironmentName, '--new-env', $newEnvironmentName,
        '--count', '1', '--max-input-bytes', [string]$inputLimit, '--max-output-bytes', [string]$outputLimit
    )
    $quotedToolArguments = @()
    foreach ($toolArgument in $toolArguments) {
        $quotedToolArguments += ConvertTo-WindowsCommandArgument ([string]$toolArgument)
    }
    $processInfo = New-Object System.Diagnostics.ProcessStartInfo
    $processInfo.FileName = $afdataApplication.Source
    $processInfo.Arguments = [string]::Join(' ', [string[]]$quotedToolArguments)
    $processInfo.UseShellExecute = $false
    $processInfo.EnvironmentVariables[$oldEnvironmentName] = $oldText
    $processInfo.EnvironmentVariables[$newEnvironmentName] = $newText
    $processInfo.RedirectStandardInput = $true
    $processInfo.RedirectStandardOutput = $true
    $processInfo.RedirectStandardError = $true
    $toolProcess = New-Object System.Diagnostics.Process
    $toolProcess.StartInfo = $processInfo
    try {
        [void]$toolProcess.Start()
        $toolProcess.StandardInput.Close()
        $stdoutTask = $toolProcess.StandardOutput.ReadToEndAsync()
        $stderrTask = $toolProcess.StandardError.ReadToEndAsync()
        $toolProcess.WaitForExit()
        $toolExitCode = $toolProcess.ExitCode
        $toolStdout = $stdoutTask.Result
        $toolStderr = $stderrTask.Result
    }
    finally {
        $toolProcess.Dispose()
    }
    if ($toolStdout.Length -gt 0) {
        [System.Console]::Out.Write($toolStdout)
    }
    if ($toolStderr.Length -gt 0) {
        [System.Console]::Error.Write($toolStderr)
    }
    if ($toolExitCode -ne 0) {
        [System.IO.File]::WriteAllBytes($targetPath, $originalBytes)
        exit 1
    }

    $actualBytes = [System.IO.File]::ReadAllBytes($targetPath)
    $sameBytes = $actualBytes.Length -eq $expectedBytes.Length
    if ($sameBytes) {
        for ($byteIndex = 0; $byteIndex -lt $expectedBytes.Length; $byteIndex++) {
            if ($actualBytes[$byteIndex] -ne $expectedBytes[$byteIndex]) {
                $sameBytes = $false
                break
            }
        }
    }
    if (-not $sameBytes) {
        [System.IO.File]::WriteAllBytes($targetPath, $originalBytes)
        throw 'afdata produced an unexpected byte result; original restored.'
    }

    exit 0
}
catch {
    [System.Console]::Error.WriteLine('Invalid input or replacement failed: ' + $_.Exception.Message)
    exit 1
}
