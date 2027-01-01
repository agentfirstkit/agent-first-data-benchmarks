Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($args.Count -ne 1) {
    [Console]::Error.WriteLine('Expected exactly one argument: ROOT')
    exit 1
}

$rootArg = $args[0]
if ($null -eq $rootArg -or $rootArg.Length -eq 0) {
    [Console]::Error.WriteLine('ROOT must not be empty')
    exit 1
}

$currentDir = [Environment]::CurrentDirectory
try {
    if ([IO.Path]::IsPathRooted($rootArg)) {
        $rootPath = [IO.Path]::GetFullPath($rootArg)
    }
    else {
        $rootPath = [IO.Path]::GetFullPath([IO.Path]::Combine($currentDir, $rootArg))
    }
}
catch {
    [Console]::Error.WriteLine('Invalid ROOT path')
    exit 1
}

try {
    $rootAttrs = [IO.File]::GetAttributes($rootPath)
    if (($rootAttrs -band [IO.FileAttributes]::Directory) -eq 0) {
        [Console]::Error.WriteLine('ROOT is not a directory')
        exit 1
    }
    if (($rootAttrs -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        [Console]::Error.WriteLine('ROOT must not be a link')
        exit 1
    }
}
catch {
    [Console]::Error.WriteLine('ROOT is missing or inaccessible')
    exit 1
}

$inputPath = [IO.Path]::Combine($rootPath, 'input.bin')
$outputPath = [IO.Path]::Combine($rootPath, 'preview.bin')

try {
    $inputAttrs = [IO.File]::GetAttributes($inputPath)
    if (($inputAttrs -band [IO.FileAttributes]::Directory) -ne 0) {
        [Console]::Error.WriteLine('Input is not a regular file')
        exit 1
    }
    if (($inputAttrs -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        [Console]::Error.WriteLine('Input must not be a link')
        exit 1
    }
}
catch {
    [Console]::Error.WriteLine('Input is missing or inaccessible')
    exit 1
}

$outputExists = $false
try {
    [void][IO.File]::GetAttributes($outputPath)
    $outputExists = $true
}
catch [IO.FileNotFoundException] {
    $outputExists = $false
}
catch [IO.DirectoryNotFoundException] {
    $outputExists = $false
}
catch {
    [Console]::Error.WriteLine('Destination is inaccessible')
    exit 1
}
if ($outputExists) {
    [Console]::Error.WriteLine('Destination already exists')
    exit 1
}

$buffer = New-Object byte[] 17
$offset = 0
$inputStream = $null
try {
    $inputStream = New-Object IO.FileStream($inputPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    while ($offset -lt 17) {
        $readCount = $inputStream.Read($buffer, $offset, 17 - $offset)
        if ($readCount -le 0) {
            break
        }
        $offset += $readCount
    }
    $inputStream.Dispose()
    $inputStream = $null
}
catch {
    if ($null -ne $inputStream) {
        try { $inputStream.Dispose() } catch { }
    }
    [Console]::Error.WriteLine('Unable to read input')
    exit 1
}

$outputStream = $null
$created = $false
try {
    $outputStream = New-Object IO.FileStream($outputPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    $created = $true
    if ($offset -gt 0) {
        $outputStream.Write($buffer, 0, $offset)
    }
    $outputStream.Flush()
    $outputStream.Dispose()
    $outputStream = $null
    exit 0
}
catch {
    if ($null -ne $outputStream) {
        try { $outputStream.Dispose() } catch { }
        $outputStream = $null
    }
    if ($created) {
        try { [IO.File]::Delete($outputPath) } catch { }
    }
    [Console]::Error.WriteLine('Unable to create destination')
    exit 1
}
