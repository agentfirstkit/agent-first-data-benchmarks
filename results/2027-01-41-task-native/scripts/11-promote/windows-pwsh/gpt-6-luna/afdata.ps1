$ErrorActionPreference = 'Stop'

try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one positional ROOT argument.'
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) {
        throw 'ROOT must be a non-empty directory path.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    $rootItem = Get-Item -LiteralPath $rootPath -Force
    if (-not $rootItem.PSIsContainer -or (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ROOT must be a regular directory, not a link.'
    }

    $ticketPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootPath, 'ticket.json'))
    $rootPrefix = $rootPath
    if (-not $rootPrefix.EndsWith([System.IO.Path]::DirectorySeparatorChar.ToString()) -and
        -not $rootPrefix.EndsWith([System.IO.Path]::AltDirectorySeparatorChar.ToString())) {
        $rootPrefix += [System.IO.Path]::DirectorySeparatorChar
    }
    if (-not $ticketPath.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw 'ticket.json is not inside ROOT.'
    }

    $ticketItem = Get-Item -LiteralPath $ticketPath -Force
    if ($ticketItem.PSIsContainer -or (($ticketItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ticket.json must be a regular file, not a link.'
    }

    $afdataOutput = @(& afdata edit $ticketPath `
        --expect /approved --equals-json true `
        --expect /state --equals-text ready `
        --set /state --text active `
        --unset /draft `
        --add /history --text active `
        --require-existing)
    $afdataStatus = $LASTEXITCODE
    if ($afdataStatus -ne 0) {
        throw 'afdata rejected ticket.json; no changes were published.'
    }
    if ($afdataOutput.Count -ne 1) {
        throw 'afdata returned an unexpected result.'
    }
    $afdataEvent = [string]$afdataOutput[0] | ConvertFrom-Json
    if ($afdataEvent.kind -cne 'result' -or
        $afdataEvent.result.code -cne 'document_edited' -or
        $afdataEvent.result.changed -ne $true -or
        $afdataEvent.result.skipped -ne $false) {
        throw 'afdata did not confirm the ticket update.'
    }

    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
