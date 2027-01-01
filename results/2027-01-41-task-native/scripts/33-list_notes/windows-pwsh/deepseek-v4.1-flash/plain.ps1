$ErrorActionPreference = 'Stop'

try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one argument: ROOT'
    }

    $rootArg = $args[0]
    if (-not ($rootArg -is [string])) {
        throw 'ROOT must be a string'
    }
    if ([string]::IsNullOrEmpty($rootArg)) {
        throw 'ROOT must not be empty'
    }

    $baseLocation = Get-Location
    if ($null -eq $baseLocation -or [string]::IsNullOrEmpty($baseLocation.ProviderPath)) {
        throw 'Unable to determine the current directory'
    }
    $basePath = $baseLocation.ProviderPath

    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootCombined = $rootArg
    } else {
        $rootCombined = [System.IO.Path]::Combine($basePath, $rootArg)
    }
    $rootFull = [System.IO.Path]::GetFullPath($rootCombined)

    if (-not [System.IO.Directory]::Exists($rootFull)) {
        throw 'ROOT is not an existing directory'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootFull)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT is not a directory'
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link or reparse point'
    }

    $notesFull = [System.IO.Path]::Combine($rootFull, 'notes')
    if (-not [System.IO.Directory]::Exists($notesFull)) {
        throw 'notes is absent or is not a directory'
    }
    $notesAttributes = [System.IO.File]::GetAttributes($notesFull)
    if (($notesAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'notes is not a directory'
    }
    if (($notesAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'notes must not be a link or reparse point'
    }

    $indexPath = [System.IO.Path]::Combine($rootFull, 'index.json')
    $indexInfo = New-Object System.IO.FileInfo -ArgumentList $indexPath
    if ($indexInfo.Exists) {
        $indexAttributes = $indexInfo.Attributes
        if (($indexAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
            throw 'index.json is a directory'
        }
        if (($indexAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'index.json must not be a link or reparse point'
        }
        $indexExists = $true
    } elseif ([System.IO.Directory]::Exists($indexPath)) {
        throw 'index.json is a directory'
    } else {
        $indexExists = $false
    }

    $nameList = New-Object 'System.Collections.Generic.List[string]'
    $notesDirectory = New-Object System.IO.DirectoryInfo -ArgumentList $notesFull
    foreach ($entry in $notesDirectory.EnumerateFileSystemInfos()) {
        $entryAttributes = $entry.Attributes
        if (($entryAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
            continue
        }
        if (($entryAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            continue
        }
        if (-not ($entry -is [System.IO.FileInfo])) {
            continue
        }
        $entryName = $entry.Name
        if ($entryName.EndsWith('.md', [System.StringComparison]::Ordinal)) {
            [void]$nameList.Add($entryName)
        }
    }

    $nameArray = $nameList.ToArray()
    $keyList = New-Object 'System.Collections.Generic.List[string]'
    for ($nameIndex = 0; $nameIndex -lt $nameArray.Length; $nameIndex++) {
        $utf8Bytes = [System.Text.Encoding]::UTF8.GetBytes($nameArray[$nameIndex])
        $hexKey = [System.BitConverter]::ToString($utf8Bytes).Replace('-', '')
        [void]$keyList.Add($hexKey)
    }
    $keyArray = $keyList.ToArray()
    [System.Array]::Sort($keyArray, $nameArray, [System.StringComparer]::Ordinal)

    $jsonBuilder = New-Object System.Text.StringBuilder
    [void]$jsonBuilder.Append('[')
    for ($arrayIndex = 0; $arrayIndex -lt $nameArray.Length; $arrayIndex++) {
        if ($arrayIndex -gt 0) {
            [void]$jsonBuilder.Append(',')
        }
        [void]$jsonBuilder.Append('"')
        $nameText = $nameArray[$arrayIndex]
        foreach ($nameChar in $nameText.ToCharArray()) {
            $charCode = [int]$nameChar
            if ($nameChar -eq '"') {
                [void]$jsonBuilder.Append('\"')
            } elseif ($nameChar -eq '\') {
                [void]$jsonBuilder.Append('\\')
            } elseif ($charCode -eq 8) {
                [void]$jsonBuilder.Append('\b')
            } elseif ($charCode -eq 12) {
                [void]$jsonBuilder.Append('\f')
            } elseif ($charCode -eq 10) {
                [void]$jsonBuilder.Append('\n')
            } elseif ($charCode -eq 13) {
                [void]$jsonBuilder.Append('\r')
            } elseif ($charCode -eq 9) {
                [void]$jsonBuilder.Append('\t')
            } elseif ($charCode -lt 32 -or $charCode -ge 127) {
                [void]$jsonBuilder.Append('\u')
                [void]$jsonBuilder.Append($charCode.ToString('X4', [System.Globalization.CultureInfo]::InvariantCulture))
            } else {
                [void]$jsonBuilder.Append($nameChar)
            }
        }
        [void]$jsonBuilder.Append('"')
    }
    [void]$jsonBuilder.Append(']')

    $jsonText = $jsonBuilder.ToString()
    $jsonBytes = [System.Text.Encoding]::UTF8.GetBytes($jsonText)

    $tempName = '.index.' + [System.Guid]::NewGuid().ToString('N') + '.tmp'
    $tempPath = [System.IO.Path]::Combine($rootFull, $tempName)
    $stream = $null
    try {
        $stream = [System.IO.File]::Open($tempPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $stream.Write($jsonBytes, 0, $jsonBytes.Length)
        $stream.Flush($true)
        $stream.Dispose()
        $stream = $null

        if ($indexExists) {
            [System.IO.File]::Replace($tempPath, $indexPath, [NullString]::Value)
        } else {
            [System.IO.File]::Move($tempPath, $indexPath)
        }
    } finally {
        if ($null -ne $stream) {
            try {
                $stream.Dispose()
            } catch {
            }
        }
        if ([System.IO.File]::Exists($tempPath)) {
            try {
                [System.IO.File]::Delete($tempPath)
            } catch {
            }
        }
    }
} catch {
    $failureMessage = $_.Exception.Message
    [Console]::Error.WriteLine('Error: ' + $failureMessage)
    exit 1
}

exit 0
