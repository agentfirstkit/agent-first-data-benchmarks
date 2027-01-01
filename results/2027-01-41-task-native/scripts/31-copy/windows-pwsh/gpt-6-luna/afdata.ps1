# Standalone Windows PowerShell 5.1 script. The root is taken from $args so
# positional values beginning with a dash are not interpreted as parameters.
$ErrorActionPreference = 'Stop'

function Get-PathAttributes {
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

try {
    if ($args.Count -ne 1) {
        throw 'Usage: solution.ps1 ROOT'
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) {
        throw 'ROOT must not be empty.'
    }
    if ($rootArgument.StartsWith('\\')) {
        throw 'Network roots are not supported.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if ($rootPath.StartsWith('\\')) {
        throw 'Network roots are not supported.'
    }
    $rootAttributes = Get-PathAttributes $rootPath
    if ($null -eq $rootAttributes -or (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0)) {
        throw 'ROOT must be an existing directory.'
    }

    # Refuse reparse points on the root path and its ancestors as well as below it.
    $pathCursor = $rootPath
    while ($null -ne $pathCursor) {
        $cursorAttributes = Get-PathAttributes $pathCursor
        if ($null -eq $cursorAttributes) {
            throw 'A directory in ROOT''s path does not exist.'
        }
        if (($cursorAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'Symbolic links and other reparse points are not supported.'
        }
        $parentDirectory = [System.IO.Directory]::GetParent($pathCursor)
        if ($null -eq $parentDirectory) {
            break
        }
        $pathCursor = $parentDirectory.FullName
    }

    $listPath = [System.IO.Path]::Combine($rootPath, 'list.txt')
    $listAttributes = Get-PathAttributes $listPath
    if ($null -eq $listAttributes) {
        throw 'ROOT/list.txt does not exist.'
    }
    if (($listAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or
        ($listAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
        ($listAttributes -band [System.IO.FileAttributes]::Device) -ne 0) {
        throw 'ROOT/list.txt must be a regular file and not a link.'
    }

    $sourceDirectory = [System.IO.Path]::Combine($rootPath, 'src')
    $targetDirectory = [System.IO.Path]::Combine($rootPath, 'out')
    $sourceDirectoryAttributes = Get-PathAttributes $sourceDirectory
    $targetDirectoryAttributes = Get-PathAttributes $targetDirectory
    if ($null -eq $sourceDirectoryAttributes -or
        (($sourceDirectoryAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) -or
        (($sourceDirectoryAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ROOT/src must be an existing directory and not a link.'
    }
    if ($null -eq $targetDirectoryAttributes -or
        (($targetDirectoryAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) -or
        (($targetDirectoryAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ROOT/out must be an existing directory and not a link.'
    }

    # afdata performs strict UTF-8 line decoding, including LF, CRLF and a final
    # unterminated line. Keep its result intact; do not trim filenames.
    $lineEvents = & afdata text lines $listPath
    $afdataExitCode = $LASTEXITCODE
    if ($afdataExitCode -ne 0) {
        throw "afdata could not read list.txt (exit code $afdataExitCode)."
    }
    $eventText = @($lineEvents) -join [Environment]::NewLine
    $lineEvent = ConvertFrom-Json -InputObject $eventText
    if ($null -eq $lineEvent -or $lineEvent.kind -ne 'result' -or
        $null -eq $lineEvent.result -or $null -eq $lineEvent.result.value) {
        throw 'afdata returned an unexpected line result.'
    }
    if ($lineEvent.result.value -isnot [System.Array]) {
        throw 'afdata returned an unexpected line collection.'
    }

    $seenNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $copyPairs = New-Object 'System.Collections.Generic.List[object]'
    $invalidNameCharacters = [System.IO.Path]::GetInvalidFileNameChars()
    foreach ($lineValue in $lineEvent.result.value) {
        if ($lineValue -isnot [string]) {
            throw 'Every list entry must be text.'
        }
        if ($lineValue.Length -eq 0) {
            continue
        }
        if ($lineValue -eq '.' -or $lineValue -eq '..' -or
            $lineValue.IndexOf('/') -ge 0 -or $lineValue.IndexOf('\') -ge 0 -or
            $lineValue.IndexOf(':') -ge 0) {
            throw "Invalid leaf filename in list.txt: '$lineValue'"
        }
        foreach ($badCharacter in $invalidNameCharacters) {
            if ($lineValue.IndexOf($badCharacter) -ge 0) {
                throw "Invalid leaf filename in list.txt: '$lineValue'"
            }
        }
        if ($lineValue.EndsWith('.')) {
            throw "Invalid Windows filename in list.txt: '$lineValue'"
        }
        if (-not $seenNames.Add($lineValue)) {
            throw "Repeated filename in list.txt: '$lineValue'"
        }

        $deviceBase = $lineValue.Split('.')[0].TrimEnd(' ')
        if ($deviceBase -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$') {
            throw "Invalid Windows filename in list.txt: '$lineValue'"
        }

        $sourcePath = [System.IO.Path]::Combine($sourceDirectory, $lineValue)
        $targetPath = [System.IO.Path]::Combine($targetDirectory, $lineValue)
        $inputAttributes = Get-PathAttributes $sourcePath
        if ($null -eq $inputAttributes) {
            throw "Missing input file: '$lineValue'"
        }
        if (($inputAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or
            ($inputAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
            ($inputAttributes -band [System.IO.FileAttributes]::Device) -ne 0) {
            throw "Input is not a regular file: '$lineValue'"
        }
        $existingTargetAttributes = Get-PathAttributes $targetPath
        if ($null -ne $existingTargetAttributes) {
            throw "Target already exists: '$lineValue'"
        }
        $copyPairs.Add([pscustomobject]@{ Source = $sourcePath; Target = $targetPath })
    }

    # All list entries and all destinations have been validated before the first
    # change. afdata copies exact file bytes and refuses a pre-existing target.
    foreach ($copyPair in $copyPairs) {
        & afdata file copy $copyPair.Source $copyPair.Target --under $rootPath --verify-content | Out-Null
        $afdataExitCode = $LASTEXITCODE
        if ($afdataExitCode -ne 0) {
            throw "afdata failed to copy '$($copyPair.Source)' (exit code $afdataExitCode)."
        }
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
