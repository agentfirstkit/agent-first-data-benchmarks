$ErrorActionPreference = 'Stop'
$destinationCreated = $false
$destinationPath = $null
$fileStream = $null

try {
    if ($args.Count -lt 1) {
        throw 'A ROOT directory argument is required.'
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootArgument)) {
        throw 'ROOT must be a non-empty directory path.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT is not a directory.'
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $firstPath = [System.IO.Path]::Combine($rootPath, 'first.bin')
    $secondPath = [System.IO.Path]::Combine($rootPath, 'second.bin')
    $destinationPath = [System.IO.Path]::Combine($rootPath, 'bundle.bin')

    $firstAttributes = [System.IO.File]::GetAttributes($firstPath)
    if (($firstAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or
        ($firstAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
        ($firstAttributes -band [System.IO.FileAttributes]::Device) -ne 0) {
        throw 'first.bin must be a regular file, not a directory or link.'
    }

    $secondAttributes = [System.IO.File]::GetAttributes($secondPath)
    if (($secondAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or
        ($secondAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
        ($secondAttributes -band [System.IO.FileAttributes]::Device) -ne 0) {
        throw 'second.bin must be a regular file, not a directory or link.'
    }

    $destinationExists = $false
    try {
        $null = [System.IO.File]::GetAttributes($destinationPath)
        $destinationExists = $true
    }
    catch [System.IO.FileNotFoundException] {
    }
    catch [System.IO.DirectoryNotFoundException] {
    }
    if ($destinationExists) {
        throw 'bundle.bin already exists.'
    }

    # Read both complete inputs before creating the destination.
    $firstBytes = [System.IO.File]::ReadAllBytes($firstPath)
    $secondBytes = [System.IO.File]::ReadAllBytes($secondPath)

    $fileStream = [System.IO.File]::Open(
        $destinationPath,
        [System.IO.FileMode]::CreateNew,
        [System.IO.FileAccess]::Write,
        [System.IO.FileShare]::None
    )
    $destinationCreated = $true

    $fileStream.Write($firstBytes, 0, $firstBytes.Length)
    $fileStream.Write($secondBytes, 0, $secondBytes.Length)
    $fileStream.Flush()
    $fileStream.Dispose()
    $fileStream = $null

    exit 0
}
catch {
    if ($null -ne $fileStream) {
        try { $fileStream.Dispose() } catch { }
    }
    if ($destinationCreated -and $null -ne $destinationPath) {
        try { [System.IO.File]::Delete($destinationPath) } catch { }
    }
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
