$ErrorActionPreference = 'Stop'

function Compare-Utf8ByteArrays {
    param(
        [byte[]] $LeftBytes,
        [byte[]] $RightBytes
    )

    $limit = [Math]::Min($LeftBytes.Length, $RightBytes.Length)
    for ($position = 0; $position -lt $limit; $position++) {
        if ($LeftBytes[$position] -lt $RightBytes[$position]) { return -1 }
        if ($LeftBytes[$position] -gt $RightBytes[$position]) { return 1 }
    }
    if ($LeftBytes.Length -lt $RightBytes.Length) { return -1 }
    if ($LeftBytes.Length -gt $RightBytes.Length) { return 1 }
    return 0
}

function Sort-Utf8Entries {
    param([object[]] $Entries)

    # In-place heapsort; compares the UTF-8 byte sequences, not culture or UTF-16 text.
    $itemCount = $Entries.Length
    for ($rootIndex = [Math]::Floor($itemCount / 2) - 1; $rootIndex -ge 0; $rootIndex--) {
        $parentIndex = [int]$rootIndex
        while (($parentIndex * 2 + 1) -lt $itemCount) {
            $childIndex = $parentIndex * 2 + 1
            if (($childIndex + 1) -lt $itemCount -and (Compare-Utf8ByteArrays $Entries[$childIndex].Bytes $Entries[$childIndex + 1].Bytes) -lt 0) {
                $childIndex++
            }
            if ((Compare-Utf8ByteArrays $Entries[$parentIndex].Bytes $Entries[$childIndex].Bytes) -ge 0) { break }
            $swapEntry = $Entries[$parentIndex]
            $Entries[$parentIndex] = $Entries[$childIndex]
            $Entries[$childIndex] = $swapEntry
            $parentIndex = $childIndex
        }
    }

    for ($endIndex = $itemCount - 1; $endIndex -gt 0; $endIndex--) {
        $swapEntry = $Entries[0]
        $Entries[0] = $Entries[$endIndex]
        $Entries[$endIndex] = $swapEntry
        $heapSize = $endIndex
        $parentIndex = 0
        while (($parentIndex * 2 + 1) -lt $heapSize) {
            $childIndex = $parentIndex * 2 + 1
            if (($childIndex + 1) -lt $heapSize -and (Compare-Utf8ByteArrays $Entries[$childIndex].Bytes $Entries[$childIndex + 1].Bytes) -lt 0) {
                $childIndex++
            }
            if ((Compare-Utf8ByteArrays $Entries[$parentIndex].Bytes $Entries[$childIndex].Bytes) -ge 0) { break }
            $swapEntry = $Entries[$parentIndex]
            $Entries[$parentIndex] = $Entries[$childIndex]
            $Entries[$childIndex] = $swapEntry
            $parentIndex = $childIndex
        }
    }
}

try {
    if ($args.Length -ne 1) { throw 'Expected exactly one ROOT argument.' }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) { throw 'ROOT must not be empty.' }

    $rootPath = [IO.Path]::GetFullPath($rootArgument)
    if (-not [IO.Directory]::Exists($rootPath)) { throw 'ROOT is not an existing directory.' }

    $notesPath = [IO.Path]::Combine($rootPath, 'notes')
    if (-not [IO.Directory]::Exists($notesPath)) { throw 'ROOT/notes is not an existing directory.' }

    $indexPath = [IO.Path]::Combine($rootPath, 'index.json')
    if ([IO.Directory]::Exists($indexPath)) { throw 'index.json is not a regular file.' }
    if ([IO.File]::Exists($indexPath)) {
        $existingAttributes = [IO.File]::GetAttributes($indexPath)
        if (($existingAttributes -band [IO.FileAttributes]::Directory) -ne 0) { throw 'index.json is not a regular file.' }
    }

    $utf8Encoding = New-Object System.Text.UTF8Encoding($false)
    $entries = New-Object 'System.Collections.Generic.List[object]'
    foreach ($filePath in [IO.Directory]::GetFiles($notesPath)) {
        $fileName = [IO.Path]::GetFileName($filePath)
        if ($fileName.EndsWith('.md', [StringComparison]::Ordinal)) {
            $entries.Add([pscustomobject]@{ Name = $fileName; Bytes = $utf8Encoding.GetBytes($fileName) })
        }
    }

    $entryArray = $entries.ToArray()
    Sort-Utf8Entries $entryArray
    $nameArray = [string[]]::new($entryArray.Length)
    for ($indexPosition = 0; $indexPosition -lt $entryArray.Length; $indexPosition++) {
        $nameArray[$indexPosition] = [string]$entryArray[$indexPosition].Name
    }

    $jsonText = ConvertTo-Json -InputObject $nameArray -Compress
    $jsonBytes = $utf8Encoding.GetBytes($jsonText)

    $temporaryPath = $null
    $backupPath = $null
    for ($attemptNumber = 0; $attemptNumber -lt 10 -and $null -eq $temporaryPath; $attemptNumber++) {
        $candidatePath = [IO.Path]::Combine($rootPath, '.index.json.' + [Guid]::NewGuid().ToString('N') + '.tmp')
        try {
            $fileStream = New-Object System.IO.FileStream($candidatePath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
            $temporaryPath = $candidatePath
        }
        catch [IO.IOException] {
            if (-not ([IO.File]::Exists($candidatePath) -or [IO.Directory]::Exists($candidatePath))) { throw }
        }
    }
    if ($null -eq $temporaryPath) { throw 'Could not create a temporary file.' }

    try {
        $fileStream.Write($jsonBytes, 0, $jsonBytes.Length)
        $fileStream.Flush()
        $fileStream.Dispose()
        $fileStream = $null

        if ([IO.File]::Exists($indexPath)) {
            do {
                $backupPath = [IO.Path]::Combine($rootPath, '.index.json.' + [Guid]::NewGuid().ToString('N') + '.bak')
            } while ([IO.File]::Exists($backupPath) -or [IO.Directory]::Exists($backupPath))
            [IO.File]::Replace($temporaryPath, $indexPath, $backupPath)
            $temporaryPath = $null
            if ([IO.File]::Exists($backupPath)) { [IO.File]::Delete($backupPath) }
            $backupPath = $null
        }
        else {
            [IO.File]::Move($temporaryPath, $indexPath)
            $temporaryPath = $null
        }
    }
    finally {
        if ($null -ne $fileStream) { $fileStream.Dispose() }
        if ($null -ne $temporaryPath -and [IO.File]::Exists($temporaryPath)) { [IO.File]::Delete($temporaryPath) }
        if ($null -ne $backupPath -and [IO.File]::Exists($backupPath)) { [IO.File]::Delete($backupPath) }
    }

    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
