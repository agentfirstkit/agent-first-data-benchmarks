$ErrorActionPreference = 'Stop'
$stagingPath = $null
$backupPath = $null

try {
    $scriptArguments = @($args)
    if ($scriptArguments.Count -ne 3) {
        throw 'Expected exactly three positional arguments: ROOT OLD NEW.'
    }

    $rootArgument = [string]$scriptArguments[0]
    $oldValue = [string]$scriptArguments[1]
    $newValue = [string]$scriptArguments[2]
    if ($rootArgument.Length -eq 0) {
        throw 'ROOT must not be empty.'
    }
    if ($oldValue.Length -eq 0) {
        throw 'OLD must not be empty.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must be an existing directory.'
    }
    $rootInfo = Get-Item -LiteralPath $rootPath -Force
    if (($rootInfo -isnot [System.IO.DirectoryInfo]) -or (($rootInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ROOT must be a regular directory, not a link.'
    }

    $notesPath = [System.IO.Path]::Combine($rootPath, 'notes.txt')
    if (-not [System.IO.File]::Exists($notesPath)) {
        throw 'ROOT must contain a regular notes.txt file.'
    }
    $notesInfo = Get-Item -LiteralPath $notesPath -Force
    if (($notesInfo -isnot [System.IO.FileInfo]) -or (($notesInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'notes.txt must be a regular file, not a link.'
    }

    $originalBytes = [System.IO.File]::ReadAllBytes($notesPath)
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $originalText = $strictUtf8.GetString($originalBytes)
    $null = $strictUtf8.GetBytes($newValue)

    $firstPosition = $originalText.IndexOf($oldValue, [System.StringComparison]::Ordinal)
    if ($firstPosition -lt 0) {
        throw 'OLD does not occur in notes.txt.'
    }
    $nextPosition = $originalText.IndexOf($oldValue, ($firstPosition + 1), [System.StringComparison]::Ordinal)
    if ($nextPosition -ge 0) {
        throw 'OLD occurs more than once in notes.txt.'
    }

    $prefixLength = $strictUtf8.GetByteCount($originalText.Substring(0, $firstPosition))
    $oldByteLength = $strictUtf8.GetByteCount($oldValue)
    $replacementBytes = $strictUtf8.GetBytes($newValue)
    $expectedStream = New-Object System.IO.MemoryStream
    try {
        $expectedStream.Write($originalBytes, 0, $prefixLength)
        $expectedStream.Write($replacementBytes, 0, $replacementBytes.Length)
        $suffixOffset = $prefixLength + $oldByteLength
        $suffixLength = $originalBytes.Length - $suffixOffset
        $expectedStream.Write($originalBytes, $suffixOffset, $suffixLength)
        $expectedBytes = $expectedStream.ToArray()
    }
    finally {
        $expectedStream.Dispose()
    }

    do {
        $stagingPath = [System.IO.Path]::Combine($rootPath, ('.notes-replace-' + [Guid]::NewGuid().ToString('N') + '.tmp'))
    } while ([System.IO.File]::Exists($stagingPath) -or [System.IO.Directory]::Exists($stagingPath))

    [System.IO.File]::Copy($notesPath, $stagingPath, $false)
    $oldOption = '--old=' + $oldValue
    $newOption = '--new=' + $newValue
    $afdataOutput = & afdata text replace $stagingPath $oldOption $newOption --count 1 --max-input-bytes 2147483647 --max-output-bytes 2147483647
    if ($LASTEXITCODE -ne 0) {
        throw 'afdata could not replace the single literal occurrence.'
    }

    $eventText = (@($afdataOutput) -join [System.Environment]::NewLine).Trim()
    $event = ConvertFrom-Json -InputObject $eventText -ErrorAction Stop
    if (($event.kind -cne 'result') -or ($event.result.changed -ne $true) -or ($event.result.replaced_count -ne 1)) {
        throw 'afdata did not report exactly one replacement.'
    }

    $stagedBytes = [System.IO.File]::ReadAllBytes($stagingPath)
    if ($stagedBytes.Length -ne $expectedBytes.Length) {
        throw 'The staged replacement did not preserve the expected bytes.'
    }
    for ($byteIndex = 0; $byteIndex -lt $expectedBytes.Length; $byteIndex++) {
        if ($stagedBytes[$byteIndex] -ne $expectedBytes[$byteIndex]) {
            throw 'The staged replacement did not preserve the expected bytes.'
        }
    }

    do {
        $backupPath = [System.IO.Path]::Combine($rootPath, ('.notes-replace-' + [Guid]::NewGuid().ToString('N') + '.bak'))
    } while ([System.IO.File]::Exists($backupPath) -or [System.IO.Directory]::Exists($backupPath))

    [System.IO.File]::Replace($stagingPath, $notesPath, $backupPath)
    $stagingPath = $null
    [System.IO.File]::Delete($backupPath)
    $backupPath = $null
}
catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
finally {
    if (($null -ne $stagingPath) -and [System.IO.File]::Exists($stagingPath)) {
        Remove-Item -LiteralPath $stagingPath -Force -ErrorAction SilentlyContinue
    }
    if (($null -ne $backupPath) -and [System.IO.File]::Exists($backupPath)) {
        Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue
    }
}
