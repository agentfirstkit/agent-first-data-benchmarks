$ErrorActionPreference = 'Stop'

$firstStream = $null
$secondStream = $null
$destinationStream = $null
$destinationCreated = $false
$completed = $false
$destinationPath = $null

try {
    if ($args.Count -ne 1) {
        throw 'Usage: solution.ps1 ROOT'
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootArgument)) {
        throw 'ROOT must be a non-empty directory path.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must be an existing directory.'
    }

    $firstPath = [System.IO.Path]::Combine($rootPath, 'first.bin')
    $secondPath = [System.IO.Path]::Combine($rootPath, 'second.bin')
    $destinationPath = [System.IO.Path]::Combine($rootPath, 'bundle.bin')

    if ([System.IO.Directory]::Exists($firstPath) -or -not [System.IO.File]::Exists($firstPath)) {
        throw 'first.bin must exist as a regular file.'
    }
    if ([System.IO.Directory]::Exists($secondPath) -or -not [System.IO.File]::Exists($secondPath)) {
        throw 'second.bin must exist as a regular file.'
    }
    if ([System.IO.File]::Exists($destinationPath) -or [System.IO.Directory]::Exists($destinationPath)) {
        throw 'bundle.bin already exists.'
    }

    # Open both inputs before creating the destination, so invalid/unreadable
    # inputs cannot leave any changed files behind.
    $firstStream = [System.IO.File]::Open($firstPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    $secondStream = [System.IO.File]::Open($secondPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)

    $destinationStream = [System.IO.File]::Open($destinationPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    $destinationCreated = $true

    $firstStream.CopyTo($destinationStream)
    $secondStream.CopyTo($destinationStream)
    $destinationStream.Flush()
    $destinationStream.Dispose()
    $destinationStream = $null
    $completed = $true
}
catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
}
finally {
    if ($null -ne $destinationStream) {
        try { $destinationStream.Dispose() } catch { }
        $destinationStream = $null
    }
    if ($null -ne $firstStream) {
        try { $firstStream.Dispose() } catch { }
        $firstStream = $null
    }
    if ($null -ne $secondStream) {
        try { $secondStream.Dispose() } catch { }
        $secondStream = $null
    }

    if ($destinationCreated -and -not $completed) {
        try {
            [System.IO.File]::Delete($destinationPath)
        }
        catch {
            [System.Console]::Error.WriteLine('Failed to remove incomplete bundle.bin: ' + $_.Exception.Message)
        }
    }
}

if ($completed) {
    exit 0
}
exit 1
