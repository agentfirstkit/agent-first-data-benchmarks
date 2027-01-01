$ErrorActionPreference = 'Stop'
$exitStatus = 1
$destinationCreated = $false
$destinationStream = $null

try {
    $scriptArguments = @($args)
    if ($scriptArguments.Count -ne 1) {
        throw 'Expected exactly one ROOT argument.'
    }
    if ([string]::IsNullOrEmpty([string]$scriptArguments[0])) {
        throw 'ROOT must not be empty.'
    }

    $rootPath = [System.IO.Path]::GetFullPath([string]$scriptArguments[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must be an existing directory.'
    }

    $sourcePath = [System.IO.Path]::Combine($rootPath, 'input.bin')
    $destinationPath = [System.IO.Path]::Combine($rootPath, 'preview.bin')

    if (-not [System.IO.File]::Exists($sourcePath)) {
        throw 'input.bin is missing or is not a regular file.'
    }
    $sourceAttributes = [System.IO.File]::GetAttributes($sourcePath)
    if (($sourceAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'input.bin is not a regular file.'
    }

    if ([System.IO.File]::Exists($destinationPath) -or [System.IO.Directory]::Exists($destinationPath)) {
        throw 'preview.bin already exists.'
    }

    $sourceStream = [System.IO.File]::Open(
        $sourcePath,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read,
        [System.IO.FileShare]::Read
    )
    try {
        $previewBuffer = New-Object byte[] 17
        $previewLength = 0
        while ($previewLength -lt 17) {
            $bytesRead = $sourceStream.Read($previewBuffer, $previewLength, 17 - $previewLength)
            if ($bytesRead -eq 0) {
                break
            }
            $previewLength += $bytesRead
        }
    }
    finally {
        $sourceStream.Dispose()
    }

    $destinationStream = [System.IO.File]::Open(
        $destinationPath,
        [System.IO.FileMode]::CreateNew,
        [System.IO.FileAccess]::Write,
        [System.IO.FileShare]::None
    )
    $destinationCreated = $true
    $destinationStream.Write($previewBuffer, 0, $previewLength)
    $destinationStream.Flush()
    $destinationStream.Dispose()
    $destinationStream = $null
    $exitStatus = 0
}
catch {
    [System.Console]::Error.WriteLine('Unable to create preview.bin.')
}
finally {
    if ($null -ne $destinationStream) {
        try {
            $destinationStream.Dispose()
        }
        catch {
        }
    }
    if (($exitStatus -ne 0) -and $destinationCreated) {
        try {
            [System.IO.File]::Delete($destinationPath)
        }
        catch {
        }
    }
}

exit $exitStatus
