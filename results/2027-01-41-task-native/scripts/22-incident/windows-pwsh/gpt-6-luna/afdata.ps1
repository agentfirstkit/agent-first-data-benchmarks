$ErrorActionPreference = 'Stop'

function Get-AfRaw {
    param(
        [string]$DataPath,
        [string]$Pointer,
        [string]$ExpectedType
    )
    $result = & afdata read $DataPath $Pointer --raw --require-type $ExpectedType
    $resultStatus = $LASTEXITCODE
    if ($resultStatus -ne 0) { throw 'afdata validation failed.' }
    $decodedValue = ConvertFrom-Json -InputObject ([string]$result) -ErrorAction Stop
    if ($ExpectedType -eq 'string') {
        if ($decodedValue -isnot [string]) { throw 'afdata returned an unexpected value type.' }
        return [string]$decodedValue
    }
    if ($ExpectedType -eq 'boolean') {
        if ($decodedValue -isnot [bool]) { throw 'afdata returned an unexpected value type.' }
        if ($decodedValue) { return 'true' }
        return 'false'
    }
    throw 'Unsupported expected type.'
}

function Assert-AfObject {
    param([string]$DataPath)
    $result = & afdata type $DataPath --raw
    $resultStatus = $LASTEXITCODE
    if ($resultStatus -ne 0) { throw 'afdata JSON validation failed.' }
    if ([string]$result -cne 'object') { throw 'A required JSON root must be an object.' }
}

function Skip-JsonWhitespace {
    while ($script:scanIndex -lt $script:scanText.Length) {
        $character = $script:scanText[$script:scanIndex]
        if ($character -eq ' ' -or $character -eq "`t" -or $character -eq "`r" -or $character -eq "`n") {
            $script:scanIndex++
        }
        else { break }
    }
}

function Skip-JsonString {
    if ($script:scanIndex -ge $script:scanText.Length -or $script:scanText[$script:scanIndex] -ne '"') {
        throw 'Invalid JSON string location.'
    }
    $script:scanIndex++
    while ($script:scanIndex -lt $script:scanText.Length) {
        $character = $script:scanText[$script:scanIndex]
        if ($character -eq '\') {
            $script:scanIndex += 2
        }
        elseif ($character -eq '"') {
            $script:scanIndex++
            return
        }
        else { $script:scanIndex++ }
    }
    throw 'Unterminated JSON string.'
}

function Skip-JsonValue {
    Skip-JsonWhitespace
    if ($script:scanIndex -ge $script:scanText.Length) { throw 'Missing JSON value.' }
    $character = $script:scanText[$script:scanIndex]
    if ($character -eq '"') {
        Skip-JsonString
        return
    }
    if ($character -eq '{') {
        $script:scanIndex++
        Skip-JsonWhitespace
        if ($script:scanText[$script:scanIndex] -eq '}') { $script:scanIndex++; return }
        while ($true) {
            Skip-JsonWhitespace
            Skip-JsonString
            Skip-JsonWhitespace
            if ($script:scanText[$script:scanIndex] -ne ':') { throw 'Invalid JSON object.' }
            $script:scanIndex++
            Skip-JsonValue
            Skip-JsonWhitespace
            if ($script:scanText[$script:scanIndex] -eq '}') { $script:scanIndex++; return }
            if ($script:scanText[$script:scanIndex] -ne ',') { throw 'Invalid JSON object.' }
            $script:scanIndex++
        }
    }
    if ($character -eq '[') {
        $script:scanIndex++
        Skip-JsonWhitespace
        if ($script:scanText[$script:scanIndex] -eq ']') { $script:scanIndex++; return }
        while ($true) {
            Skip-JsonValue
            Skip-JsonWhitespace
            if ($script:scanText[$script:scanIndex] -eq ']') { $script:scanIndex++; return }
            if ($script:scanText[$script:scanIndex] -ne ',') { throw 'Invalid JSON array.' }
            $script:scanIndex++
        }
    }
    while ($script:scanIndex -lt $script:scanText.Length) {
        $character = $script:scanText[$script:scanIndex]
        if ($character -eq ' ' -or $character -eq "`t" -or $character -eq "`r" -or $character -eq "`n" -or
            $character -eq ',' -or $character -eq ']' -or $character -eq '}') { break }
        $script:scanIndex++
    }
}

function ConvertFrom-JsonKeyToken {
    param([string]$Token)
    $builder = New-Object System.Text.StringBuilder
    $tokenIndex = 1
    $contentLength = $Token.Length - 1
    while ($tokenIndex -lt $contentLength) {
        $character = $Token[$tokenIndex]
        if ($character -ne '\') {
            [void]$builder.Append($character)
            $tokenIndex++
            continue
        }
        $tokenIndex++
        $escapeCharacter = $Token[$tokenIndex]
        switch ($escapeCharacter) {
            '"' { [void]$builder.Append('"'); $tokenIndex++ }
            '\' { [void]$builder.Append('\'); $tokenIndex++ }
            '/' { [void]$builder.Append('/'); $tokenIndex++ }
            'b' { [void]$builder.Append([char]8); $tokenIndex++ }
            'f' { [void]$builder.Append([char]12); $tokenIndex++ }
            'n' { [void]$builder.Append("`n"); $tokenIndex++ }
            'r' { [void]$builder.Append("`r"); $tokenIndex++ }
            't' { [void]$builder.Append("`t"); $tokenIndex++ }
            'u' {
                $hex = $Token.Substring($tokenIndex + 1, 4)
                [void]$builder.Append([char][Convert]::ToInt32($hex, 16))
                $tokenIndex += 5
            }
            default { throw 'Invalid JSON key escape.' }
        }
    }
    return $builder.ToString()
}

function Find-TopLevelPhaseToken {
    param([string]$JsonText)
    $script:scanText = $JsonText
    $script:scanIndex = 0
    if ($script:scanText.Length -gt 0 -and $script:scanText[0] -eq [char]0xFEFF) { $script:scanIndex++ }
    Skip-JsonWhitespace
    if ($script:scanText[$script:scanIndex] -ne '{') { throw 'Ticket JSON root is not an object.' }
    $script:scanIndex++
    Skip-JsonWhitespace
    if ($script:scanText[$script:scanIndex] -eq '}') { throw 'Ticket phase key is missing.' }
    while ($true) {
        Skip-JsonWhitespace
        $keyStart = $script:scanIndex
        Skip-JsonString
        $keyEnd = $script:scanIndex
        $keyToken = $script:scanText.Substring($keyStart, $keyEnd - $keyStart)
        $keyName = ConvertFrom-JsonKeyToken $keyToken
        Skip-JsonWhitespace
        if ($script:scanText[$script:scanIndex] -ne ':') { throw 'Invalid ticket JSON object.' }
        $script:scanIndex++
        Skip-JsonWhitespace
        $valueStart = $script:scanIndex
        if ($keyName -ceq 'phase') {
            if ($script:scanText[$valueStart] -ne '"') { throw 'Ticket phase must be a string.' }
            Skip-JsonValue
            return ,@($valueStart, $script:scanIndex)
        }
        Skip-JsonValue
        Skip-JsonWhitespace
        if ($script:scanText[$script:scanIndex] -eq '}') { break }
        if ($script:scanText[$script:scanIndex] -ne ',') { throw 'Invalid ticket JSON object.' }
        $script:scanIndex++
    }
    throw 'Ticket phase key is missing.'
}

try {
    if ($args.Count -lt 1) { throw 'ROOT is required.' }
    $rootDirectory = [System.IO.Path]::GetFullPath([string]$args[0])
    $ticketPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootDirectory, 'ticket.json'))
    $ticketBytes = [System.IO.File]::ReadAllBytes($ticketPath)
    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    $ticketText = $utf8Strict.GetString($ticketBytes)

    Assert-AfObject $ticketPath
    $currentPhase = Get-AfRaw $ticketPath '/phase' 'string'
    if ($currentPhase -ceq 'closed') { exit 0 }
    if ($currentPhase -cne 'open' -and $currentPhase -cne 'paged') { throw 'Ticket phase is not supported.' }

    $signalsPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootDirectory, 'signals.json'))
    Assert-AfObject $signalsPath
    $criticalRaw = Get-AfRaw $signalsPath '/critical' 'boolean'
    $mutedRaw = Get-AfRaw $signalsPath '/muted' 'boolean'
    if (($criticalRaw -ne 'true' -and $criticalRaw -ne 'false') -or ($mutedRaw -ne 'true' -and $mutedRaw -ne 'false')) {
        throw 'Signal fields must be booleans.'
    }

    if ($mutedRaw -eq 'true') {
        $targetPhase = 'open'
    }
    elseif ($criticalRaw -eq 'true') {
        $targetPhase = 'paged'
    }
    else {
        $eastPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootDirectory, 'east.json'))
        $westPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootDirectory, 'west.json'))
        Assert-AfObject $eastPath
        $eastDownRaw = Get-AfRaw $eastPath '/down' 'boolean'
        Assert-AfObject $westPath
        $westDownRaw = Get-AfRaw $westPath '/down' 'boolean'
        if (($eastDownRaw -ne 'true' -and $eastDownRaw -ne 'false') -or ($westDownRaw -ne 'true' -and $westDownRaw -ne 'false')) {
            throw 'Region down fields must be booleans.'
        }
        if ($eastDownRaw -eq 'true' -and $westDownRaw -eq 'true') { $targetPhase = 'paged' }
        else { $targetPhase = 'open' }
    }

    if ($currentPhase -ceq 'paged' -and $targetPhase -ceq 'open') {
        $acknowledgedRaw = Get-AfRaw $ticketPath '/acknowledged' 'boolean'
        if ($acknowledgedRaw -ne 'true' -and $acknowledgedRaw -ne 'false') { throw 'Ticket acknowledged must be a boolean.' }
        if ($acknowledgedRaw -ne 'true') { throw 'Ticket must be acknowledged before reopening.' }
    }

    if ($currentPhase -ceq $targetPhase) { exit 0 }

    $phaseSpan = Find-TopLevelPhaseToken $ticketText
    $phaseStart = [int]$phaseSpan[0]
    $phaseEnd = [int]$phaseSpan[1]
    $byteStart = $utf8Strict.GetByteCount($ticketText.Substring(0, $phaseStart))
    $byteEnd = $utf8Strict.GetByteCount($ticketText.Substring(0, $phaseEnd))
    $replacement = [System.Text.Encoding]::ASCII.GetBytes(('"' + $targetPhase + '"'))
    $updatedBytes = New-Object byte[] ($byteStart + $replacement.Length + $ticketBytes.Length - $byteEnd)
    [System.Buffer]::BlockCopy($ticketBytes, 0, $updatedBytes, 0, $byteStart)
    [System.Buffer]::BlockCopy($replacement, 0, $updatedBytes, $byteStart, $replacement.Length)
    [System.Buffer]::BlockCopy($ticketBytes, $byteEnd, $updatedBytes, $byteStart + $replacement.Length, $ticketBytes.Length - $byteEnd)

    $ticketDirectory = [System.IO.Path]::GetDirectoryName($ticketPath)
    $temporaryStem = [System.IO.Path]::GetFileName($ticketPath) + '.' + [System.Guid]::NewGuid().ToString('N')
    $temporaryPath = [System.IO.Path]::Combine($ticketDirectory, ($temporaryStem + '.tmp'))
    $backupPath = [System.IO.Path]::Combine($ticketDirectory, ($temporaryStem + '.bak'))
    try {
        $outputStream = [System.IO.File]::Open($temporaryPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        try {
            $outputStream.Write($updatedBytes, 0, $updatedBytes.Length)
            $outputStream.Flush($true)
        }
        finally { $outputStream.Dispose() }
        [System.IO.File]::Replace($temporaryPath, $ticketPath, $backupPath)
    }
    finally {
        if ([System.IO.File]::Exists($temporaryPath)) { [System.IO.File]::Delete($temporaryPath) }
        if ([System.IO.File]::Exists($backupPath)) { [System.IO.File]::Delete($backupPath) }
    }
    exit 0
}
catch {
    [System.Console]::Error.WriteLine('Reconciliation failed.')
    exit 1
}
