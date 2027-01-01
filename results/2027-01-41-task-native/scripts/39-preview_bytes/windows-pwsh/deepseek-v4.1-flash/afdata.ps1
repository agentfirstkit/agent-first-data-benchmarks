$ErrorActionPreference = 'Stop'

$exitCode = 0
$rootPath = $null
$tempPath = $null

function Write-Failure {
    param([string]$Message)
    if ($null -ne $Message) {
        [Console]::Error.WriteLine($Message)
    }
}

try {
    if ($null -eq $args -or $args.Count -ne 1) {
        throw 'Expected exactly one ROOT argument.'
    }

    $rootArg = [string]$args[0]
    if ($rootArg.Length -eq 0) {
        throw 'ROOT must not be empty.'
    }

    $baseDir = (Get-Location).ProviderPath
    $combinedPath = [System.IO.Path]::Combine($baseDir, $rootArg)
    $rootPath = [System.IO.Path]::GetFullPath($combinedPath)

    try {
        $rootAttrs = [System.IO.File]::GetAttributes($rootPath)
    }
    catch {
        throw 'ROOT does not exist or cannot be inspected.'
    }
    if (($rootAttrs -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT is not a directory.'
    }
    if (($rootAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $inputPath = [System.IO.Path]::Combine($rootPath, 'input.bin')
    $destPath = [System.IO.Path]::Combine($rootPath, 'preview.bin')

    try {
        $inputAttrs = [System.IO.File]::GetAttributes($inputPath)
    }
    catch {
        throw 'input.bin is missing or cannot be inspected.'
    }
    if (($inputAttrs -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'input.bin is not a regular file.'
    }
    if (($inputAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'input.bin must not be a link.'
    }

    $destExists = $false
    if ([System.IO.File]::Exists($destPath) -or [System.IO.Directory]::Exists($destPath)) {
        $destExists = $true
    }
    else {
        try {
            [void][System.IO.File]::GetAttributes($destPath)
            $destExists = $true
        }
        catch [System.IO.FileNotFoundException] {
            $destExists = $false
        }
        catch [System.IO.DirectoryNotFoundException] {
            $destExists = $false
        }
        catch {
            $destExists = $true
        }
    }
    if ($destExists) {
        throw 'preview.bin already exists.'
    }

    $inputLength = 0L
    $prefixBytes = $null
    $inputStream = $null
    try {
        $inputStream = [System.IO.File]::Open(
            $inputPath,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            [System.IO.FileShare]::Read
        )
        $inputLength = $inputStream.Length
        if ($inputLength -gt 17L) {
            $prefixBytes = New-Object byte[] 17
            $offset = 0
            while ($offset -lt 17) {
                $readCount = $inputStream.Read($prefixBytes, $offset, 17 - $offset)
                if ($readCount -le 0) {
                    throw 'input.bin ended before the expected length.'
                }
                $offset += $readCount
            }
        }
    }
    catch {
        throw 'input.bin could not be read.'
    }
    finally {
        if ($null -ne $inputStream) {
            $inputStream.Dispose()
        }
    }

    if ($inputLength -gt 17L) {
        $tempName = '.afdata_preview_' + [Guid]::NewGuid().ToString('N') + '.tmp'
        $tempPath = [System.IO.Path]::Combine($rootPath, $tempName)

        $tempStream = $null
        try {
            $tempStream = [System.IO.File]::Open(
                $tempPath,
                [System.IO.FileMode]::CreateNew,
                [System.IO.FileAccess]::Write,
                [System.IO.FileShare]::None
            )
            $tempStream.Write($prefixBytes, 0, 17)
            $tempStream.Flush()
        }
        catch {
            throw 'Could not create the staging file.'
        }
        finally {
            if ($null -ne $tempStream) {
                $tempStream.Dispose()
            }
        }

        $copyArgs = @('file', 'copy', $tempPath, $destPath, '--under', $rootPath, '--verify-content')
        $afOut = & afdata @copyArgs
        $afStatus = $LASTEXITCODE
        if ($afStatus -ne 0) {
            if ($null -ne $afOut) {
                [Console]::Error.WriteLine(($afOut -join [Environment]::NewLine))
            }
            throw 'afdata file copy failed.'
        }

        $afText = ($afOut -join "`n")
        $afParsed = $null
        try {
            $afParsed = ConvertFrom-Json -InputObject $afText
        }
        catch {
            throw 'Could not read the afdata file copy result.'
        }
        if ($afParsed.kind -ne 'result' -or $afParsed.result.code -ne 'file_copied') {
            throw 'afdata file copy did not report success.'
        }
    }
    else {
        $copyArgs = @('file', 'copy', $inputPath, $destPath, '--under', $rootPath, '--verify-content')
        $afOut = & afdata @copyArgs
        $afStatus = $LASTEXITCODE
        if ($afStatus -ne 0) {
            if ($null -ne $afOut) {
                [Console]::Error.WriteLine(($afOut -join [Environment]::NewLine))
            }
            throw 'afdata file copy failed.'
        }

        $afText = ($afOut -join "`n")
        $afParsed = $null
        try {
            $afParsed = ConvertFrom-Json -InputObject $afText
        }
        catch {
            throw 'Could not read the afdata file copy result.'
        }
        if ($afParsed.kind -ne 'result' -or $afParsed.result.code -ne 'file_copied') {
            throw 'afdata file copy did not report success.'
        }
    }
}
catch {
    Write-Failure $_.Exception.Message
    $exitCode = 1
}
finally {
    if ($null -ne $tempPath) {
        $tempExists = $false
        try {
            $tempExists = [System.IO.File]::Exists($tempPath)
        }
        catch {
            $tempExists = $false
        }
        if ($tempExists) {
            $removeArgs = @('file', 'remove', $tempPath, '--under', $rootPath)
            $removeOut = & afdata @removeArgs
            $removeStatus = $LASTEXITCODE
            if ($removeStatus -ne 0) {
                try {
                    [System.IO.File]::Delete($tempPath)
                }
                catch {
                }
            }
            try {
                if ([System.IO.File]::Exists($tempPath)) {
                    $exitCode = 1
                }
            }
            catch {
                $exitCode = 1
            }
        }
    }
}

exit $exitCode
