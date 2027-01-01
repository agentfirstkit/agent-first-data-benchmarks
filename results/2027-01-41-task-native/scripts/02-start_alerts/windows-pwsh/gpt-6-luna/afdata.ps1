try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one ROOT argument.'
    }

    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must be an existing directory.'
    }

    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $targetPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootPath, 'monitor.toml'))
    if (-not [System.IO.File]::Exists($targetPath)) {
        throw 'monitor.toml is missing or is not a regular file.'
    }
    $targetAttributes = [System.IO.File]::GetAttributes($targetPath)
    if ((($targetAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) -or
        (($targetAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'monitor.toml must be a regular file, not a link.'
    }

    $originalBytes = [System.IO.File]::ReadAllBytes($targetPath)

    $probeOutput = & afdata read $targetPath '/delivery/alerts/enabled' --raw --input-format toml --require-type boolean 2>&1
    $probeStatus = $LASTEXITCODE
    if ($probeStatus -ne 0) {
        throw 'afdata rejected the TOML document or the required boolean field.'
    }
    $probeValue = (@($probeOutput) -join "`n").Trim()
    if ($probeValue -cne 'false' -and $probeValue -cne 'true') {
        throw 'The field did not read as a boolean.'
    }
    if ($probeValue -ceq 'true') {
        throw 'The field is already true.'
    }

    do {
        $stagePath = [System.IO.Path]::Combine([System.IO.Path]::GetDirectoryName($targetPath), ('.monitor-' + [System.Guid]::NewGuid().ToString('N') + '.tmp'))
    } while ([System.IO.File]::Exists($stagePath) -or [System.IO.Directory]::Exists($stagePath))
    do {
        $backupPath = [System.IO.Path]::Combine([System.IO.Path]::GetDirectoryName($targetPath), ('.monitor-' + [System.Guid]::NewGuid().ToString('N') + '.bak'))
    } while ([System.IO.File]::Exists($backupPath) -or [System.IO.Directory]::Exists($backupPath))
    try {
        [System.IO.File]::WriteAllBytes($stagePath, $originalBytes)

        $setOutput = & afdata set $stagePath '/delivery/alerts/enabled' --json true --input-format toml --require-existing --require-type boolean 2>&1
        $setStatus = $LASTEXITCODE
        if ($setStatus -ne 0) {
            throw 'afdata could not stage the boolean update.'
        }

        $stagedBytes = [System.IO.File]::ReadAllBytes($stagePath)
        if ($stagedBytes.Length -ne ($originalBytes.Length - 1)) {
            throw 'The staged update did not preserve document bytes.'
        }

        $firstDifference = 0
        $commonLimit = [Math]::Min($originalBytes.Length, $stagedBytes.Length)
        while ($firstDifference -lt $commonLimit -and $originalBytes[$firstDifference] -eq $stagedBytes[$firstDifference]) {
            $firstDifference++
        }

        if ($firstDifference + 5 -gt $originalBytes.Length -or $firstDifference + 4 -gt $stagedBytes.Length) {
            throw 'Could not verify the staged boolean replacement.'
        }
        $oldToken = [System.Text.Encoding]::ASCII.GetString($originalBytes, $firstDifference, 5)
        $newToken = [System.Text.Encoding]::ASCII.GetString($stagedBytes, $firstDifference, 4)
        if ($oldToken -cne 'false' -or $newToken -cne 'true') {
            throw 'The staged update was not a single false-to-true replacement.'
        }

        for ($byteIndex = 0; $byteIndex -lt $firstDifference; $byteIndex++) {
            if ($originalBytes[$byteIndex] -ne $stagedBytes[$byteIndex]) {
                throw 'The staged update changed unrelated bytes.'
            }
        }
        $originalSuffixLength = $originalBytes.Length - ($firstDifference + 5)
        $stagedSuffixLength = $stagedBytes.Length - ($firstDifference + 4)
        if ($originalSuffixLength -ne $stagedSuffixLength) {
            throw 'The staged update changed unrelated bytes.'
        }
        for ($suffixIndex = 0; $suffixIndex -lt $originalSuffixLength; $suffixIndex++) {
            if ($originalBytes[$firstDifference + 5 + $suffixIndex] -ne $stagedBytes[$firstDifference + 4 + $suffixIndex]) {
                throw 'The staged update changed unrelated bytes.'
            }
        }

        $verifyOutput = & afdata read $stagePath '/delivery/alerts/enabled' --raw --input-format toml --require-type boolean 2>&1
        $verifyStatus = $LASTEXITCODE
        if ($verifyStatus -ne 0) {
            throw 'The staged TOML failed validation.'
        }
        $verifyValue = (@($verifyOutput) -join "`n").Trim()
        if ($verifyValue -cne 'true') {
            throw 'The staged field is not true.'
        }

        [System.IO.File]::Replace($stagePath, $targetPath, $backupPath)
        if ([System.IO.File]::Exists($backupPath)) {
            [System.IO.File]::Delete($backupPath)
        }
    }
    finally {
        if ([System.IO.File]::Exists($stagePath)) {
            [System.IO.File]::Delete($stagePath)
        }
        if ([System.IO.File]::Exists($backupPath)) {
            [System.IO.File]::Delete($backupPath)
        }
    }

    exit 0
}
catch {
    [System.Console]::Error.WriteLine('Failed: invalid input or update error.')
    exit 1
}
