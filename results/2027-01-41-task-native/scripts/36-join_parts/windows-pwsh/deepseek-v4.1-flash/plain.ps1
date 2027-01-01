Set-StrictMode -Version 2.0

function Stop-WithError {
    param([string]$Message)
    [Console]::Error.WriteLine("Error: " + $Message)
    exit 1
}

function Get-LiteralPathAttributes {
    param([string]$LiteralPath)
    try {
        return [System.IO.File]::GetAttributes($LiteralPath)
    }
    catch [System.IO.FileNotFoundException] {
        return $null
    }
    catch [System.IO.DirectoryNotFoundException] {
        return $null
    }
}

if ($args.Count -ne 1) {
    Stop-WithError "Expected exactly one argument: ROOT"
}

$rootArgument = $args[0]
if ([string]::IsNullOrEmpty($rootArgument)) {
    Stop-WithError "ROOT must not be empty"
}

try {
    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
}
catch {
    Stop-WithError "ROOT is not a valid path"
}

$rootAttributes = Get-LiteralPathAttributes $rootPath
if ($null -eq $rootAttributes) {
    Stop-WithError "ROOT does not exist"
}
if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
    Stop-WithError "ROOT is not a directory"
}
if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    Stop-WithError "ROOT must not be a link"
}

$firstPath = [System.IO.Path]::Combine($rootPath, "first.bin")
$secondPath = [System.IO.Path]::Combine($rootPath, "second.bin")
$bundlePath = [System.IO.Path]::Combine($rootPath, "bundle.bin")

$firstAttributes = Get-LiteralPathAttributes $firstPath
if ($null -eq $firstAttributes) {
    Stop-WithError "first.bin does not exist"
}
if (($firstAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
    Stop-WithError "first.bin is not a regular file"
}
if (($firstAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    Stop-WithError "first.bin must not be a link"
}

$secondAttributes = Get-LiteralPathAttributes $secondPath
if ($null -eq $secondAttributes) {
    Stop-WithError "second.bin does not exist"
}
if (($secondAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
    Stop-WithError "second.bin is not a regular file"
}
if (($secondAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    Stop-WithError "second.bin must not be a link"
}

$bundleAttributes = Get-LiteralPathAttributes $bundlePath
if ($null -ne $bundleAttributes) {
    Stop-WithError "bundle.bin already exists"
}

try {
    $firstBytes = [System.IO.File]::ReadAllBytes($firstPath)
    $secondBytes = [System.IO.File]::ReadAllBytes($secondPath)
}
catch {
    Stop-WithError "Unable to read input files"
}

$bundleStream = $null
$bundleCreated = $false
try {
    $bundleStream = New-Object System.IO.FileStream($bundlePath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    $bundleCreated = $true

    if ($firstBytes.Length -gt 0) {
        $bundleStream.Write($firstBytes, 0, $firstBytes.Length)
    }
    if ($secondBytes.Length -gt 0) {
        $bundleStream.Write($secondBytes, 0, $secondBytes.Length)
    }

    $bundleStream.Flush()
    $bundleStream.Dispose()
    $bundleStream = $null
}
catch {
    $writeErrorMessage = "Unable to create bundle.bin"
    if ($null -ne $bundleStream) {
        try {
            $bundleStream.Dispose()
        }
        catch {
        }
        $bundleStream = $null
    }
    if ($bundleCreated) {
        try {
            [System.IO.File]::Delete($bundlePath)
        }
        catch {
        }
    }
    Stop-WithError $writeErrorMessage
}

exit 0
