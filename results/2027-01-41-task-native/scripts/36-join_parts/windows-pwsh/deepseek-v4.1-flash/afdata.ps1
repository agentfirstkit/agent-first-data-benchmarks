# Concatenate ROOT/first.bin and ROOT/second.bin into a new ROOT/bundle.bin.
# Uses afdata for file validation, copying, renaming, and cleanup.

function Test-EntryPresent {
    param([string]$PathToCheck)
    try {
        [void][System.IO.File]::GetAttributes($PathToCheck)
        return $true
    }
    catch [System.IO.FileNotFoundException] {
        return $false
    }
    catch [System.IO.DirectoryNotFoundException] {
        return $false
    }
}

if ($args.Count -ne 1) {
    [Console]::Error.WriteLine('Expected exactly one argument: ROOT')
    exit 1
}

$rootArg = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArg)) {
    [Console]::Error.WriteLine('ROOT must not be empty')
    exit 1
}

try {
    $rootCandidate = [System.IO.Path]::GetFullPath($rootArg)
    $rootAttrs = [System.IO.File]::GetAttributes($rootCandidate)
}
catch {
    [Console]::Error.WriteLine('ROOT does not exist or is not a valid directory')
    exit 1
}

if (($rootAttrs -band [System.IO.FileAttributes]::Directory) -eq 0) {
    [Console]::Error.WriteLine('ROOT is not a directory')
    exit 1
}
if (($rootAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    [Console]::Error.WriteLine('ROOT must not be a link or reparse point')
    exit 1
}

try {
    $rootItem = Get-Item -LiteralPath $rootCandidate -Force
    $rootFull = $rootItem.FullName
}
catch {
    [Console]::Error.WriteLine('Unable to resolve ROOT')
    exit 1
}

$firstPath = [System.IO.Path]::Combine($rootFull, 'first.bin')
$secondPath = [System.IO.Path]::Combine($rootFull, 'second.bin')
$destPath = [System.IO.Path]::Combine($rootFull, 'bundle.bin')

try {
    if (Test-EntryPresent -PathToCheck $destPath) {
        [Console]::Error.WriteLine('bundle.bin already exists')
        exit 1
    }
}
catch {
    [Console]::Error.WriteLine('Unable to inspect destination')
    exit 1
}

$inputNames = @('first.bin', 'second.bin')
$inputPaths = @()
foreach ($fileName in $inputNames) {
    $listOut = & afdata file list $rootFull --name $fileName --require-count 1 --raw 2>$null
    $listCode = $LASTEXITCODE
    if ($listCode -ne 0) {
        [Console]::Error.WriteLine("Required regular file missing: $fileName")
        exit 1
    }

    try {
        $listed = ConvertFrom-Json -InputObject $listOut
    }
    catch {
        [Console]::Error.WriteLine("Invalid validation result for $fileName")
        exit 1
    }

    if (-not ($listed -is [System.Array]) -or $listed.Count -ne 1 -or -not ($listed[0] -is [string])) {
        [Console]::Error.WriteLine("Validation result is not a singleton path for $fileName")
        exit 1
    }

    $inputPath = [System.IO.Path]::Combine($rootFull, $fileName)
    if (-not [string]::Equals([string]$listed[0], $inputPath, [System.StringComparison]::OrdinalIgnoreCase)) {
        [Console]::Error.WriteLine("Validated path does not match $fileName")
        exit 1
    }

    try {
        $inputAttrs = [System.IO.File]::GetAttributes($inputPath)
    }
    catch {
        [Console]::Error.WriteLine("Unable to inspect $fileName")
        exit 1
    }

    if (($inputAttrs -band [System.IO.FileAttributes]::Directory) -ne 0) {
        [Console]::Error.WriteLine("$fileName is not a regular file")
        exit 1
    }
    if (($inputAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        [Console]::Error.WriteLine("$fileName must not be a link or reparse point")
        exit 1
    }

    $inputPaths += $inputPath
}

$firstPath = [string]$inputPaths[0]
$secondPath = [string]$inputPaths[1]

$stagePath = $null
for ($attempt = 0; $attempt -lt 5; $attempt++) {
    $candidateStage = [System.IO.Path]::Combine($rootFull, ('.bundle.tmp.' + [Guid]::NewGuid().ToString('N')))
    try {
        $candidatePresent = Test-EntryPresent -PathToCheck $candidateStage
    }
    catch {
        [Console]::Error.WriteLine('Unable to inspect staging path')
        exit 1
    }
    if (-not $candidatePresent) {
        $stagePath = $candidateStage
        break
    }
}

if ($null -eq $stagePath) {
    [Console]::Error.WriteLine('Unable to allocate staging path')
    exit 1
}

$success = $false
try {
    $copyOut = & afdata file copy $firstPath $stagePath --under $rootFull 2>$null
    $copyCode = $LASTEXITCODE
    if ($copyCode -ne 0) {
        throw 'afdata file copy failed'
    }

    try {
        $copyEvent = ConvertFrom-Json -InputObject $copyOut
    }
    catch {
        throw 'Invalid copy result'
    }
    if ($null -eq $copyEvent -or $copyEvent.kind -ne 'result' -or $null -eq $copyEvent.result -or $copyEvent.result.code -ne 'file_copied') {
        throw 'Copy did not report success'
    }

    $stageStream = $null
    $secondStream = $null
    try {
        $stageStream = [System.IO.FileStream]::new(
            $stagePath,
            [System.IO.FileMode]::Append,
            [System.IO.FileAccess]::Write,
            [System.IO.FileShare]::None
        )
        $secondStream = [System.IO.FileStream]::new(
            $secondPath,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            [System.IO.FileShare]::Read
        )
        $secondStream.CopyTo($stageStream)
        $stageStream.Flush()
    }
    finally {
        if ($null -ne $secondStream) {
            $secondStream.Dispose()
        }
        if ($null -ne $stageStream) {
            $stageStream.Dispose()
        }
    }

    $renameOut = & afdata file rename $stagePath $destPath --under $rootFull 2>$null
    $renameCode = $LASTEXITCODE
    if ($renameCode -ne 0) {
        throw 'afdata file rename failed'
    }

    $success = $true
}
catch {
    $success = $false
}
finally {
    if (-not $success) {
        try {
            $stagePresent = Test-EntryPresent -PathToCheck $stagePath
        }
        catch {
            $stagePresent = $false
        }
        if ($stagePresent) {
            $removeOut = & afdata file remove $stagePath --under $rootFull 2>$null
            $removeCode = $LASTEXITCODE
            if ($removeCode -ne 0) {
                [Console]::Error.WriteLine('Unable to remove staging file')
            }
        }
    }
}

if (-not $success) {
    [Console]::Error.WriteLine('Unable to create bundle.bin')
    exit 1
}

exit 0
