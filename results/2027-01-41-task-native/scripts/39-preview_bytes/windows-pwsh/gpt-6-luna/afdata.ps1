$ErrorActionPreference = 'Stop'

$createdOutput = $false
$outputPath = $null

try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one positional argument: ROOT.'
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootArgument)) {
        throw 'ROOT must be a non-empty directory path.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT does not exist or is not a directory.'
    }

    $inputPath = [System.IO.Path]::Combine($rootPath, 'input.bin')
    $outputPath = [System.IO.Path]::Combine($rootPath, 'preview.bin')

    if (-not [System.IO.File]::Exists($inputPath)) {
        throw 'input.bin is missing or is not a regular file.'
    }
    if ([System.IO.Directory]::Exists($inputPath)) {
        throw 'input.bin is not a regular file.'
    }

    if ([System.IO.File]::Exists($outputPath) -or [System.IO.Directory]::Exists($outputPath)) {
        throw 'preview.bin already exists.'
    }

    # Read before creating the destination, so an input read failure changes nothing.
    $buffer = New-Object byte[] 17
    $byteCount = 0
    $inputStream = $null
    try {
        $inputStream = [System.IO.File]::Open(
            $inputPath,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            [System.IO.FileShare]::Read
        )
        while ($byteCount -lt $buffer.Length) {
            $readCount = $inputStream.Read($buffer, $byteCount, $buffer.Length - $byteCount)
            if ($readCount -eq 0) {
                break
            }
            $byteCount += $readCount
        }
    }
    finally {
        if ($null -ne $inputStream) {
            $inputStream.Dispose()
        }
    }

    $outputStream = $null
    try {
        # CreateNew is a final no-overwrite guard even if the preflight check raced.
        $outputStream = [System.IO.File]::Open(
            $outputPath,
            [System.IO.FileMode]::CreateNew,
            [System.IO.FileAccess]::Write,
            [System.IO.FileShare]::None
        )
        $createdOutput = $true
        if ($byteCount -gt 0) {
            $outputStream.Write($buffer, 0, $byteCount)
        }
        $outputStream.Flush()
    }
    finally {
        if ($null -ne $outputStream) {
            $outputStream.Dispose()
        }
    }

    exit 0
}
catch {
    if ($createdOutput -and $null -ne $outputPath) {
        try {
            [System.IO.File]::Delete($outputPath)
        }
        catch {
            # Best effort rollback if the filesystem itself refuses deletion.
        }
    }
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
