$ErrorActionPreference = 'Stop'

function Get-AfRawValue {
    param(
        [string]$FilePath,
        [string]$JsonPointer,
        [string]$ExpectedType
    )
    $commandOutput = & afdata read $FilePath $JsonPointer --raw --reveal-secret --require-type $ExpectedType 2>$null
    $commandExit = $LASTEXITCODE
    if ($commandExit -ne 0) {
        throw "afdata could not validate $JsonPointer in '$FilePath'."
    }
    return [string]::Join('', [string[]]@($commandOutput))
}

function Skip-JsonWhitespace {
    param([byte[]]$Data, [int]$Position)
    while ($Position -lt $Data.Length) {
        $currentByte = $Data[$Position]
        if ($currentByte -ne 32 -and $currentByte -ne 9 -and $currentByte -ne 10 -and $currentByte -ne 13) { break }
        $Position++
    }
    return $Position
}

function Find-JsonStringEnd {
    param([byte[]]$Data, [int]$Start)
    if ($Start -ge $Data.Length -or $Data[$Start] -ne 34) { throw 'Expected a JSON string.' }
    $cursor = $Start + 1
    while ($cursor -lt $Data.Length) {
        $currentByte = $Data[$cursor]
        if ($currentByte -eq 92) {
            $cursor += 2
            continue
        }
        if ($currentByte -eq 34) { return ($cursor + 1) }
        $cursor++
    }
    throw 'Unterminated JSON string.'
}

function Find-JsonValueEnd {
    param([byte[]]$Data, [int]$Start)
    if ($Start -ge $Data.Length) { throw 'Missing JSON value.' }
    if ($Data[$Start] -eq 34) { return (Find-JsonStringEnd -Data $Data -Start $Start) }
    if ($Data[$Start] -eq 123 -or $Data[$Start] -eq 91) {
        $nestingDepth = 0
        $cursor = $Start
        while ($cursor -lt $Data.Length) {
            $currentByte = $Data[$cursor]
            if ($currentByte -eq 34) {
                $cursor = Find-JsonStringEnd -Data $Data -Start $cursor
                continue
            }
            if ($currentByte -eq 123 -or $currentByte -eq 91) { $nestingDepth++ }
            elseif ($currentByte -eq 125 -or $currentByte -eq 93) {
                $nestingDepth--
                if ($nestingDepth -eq 0) { return ($cursor + 1) }
            }
            $cursor++
        }
        throw 'Unterminated JSON container.'
    }
    $cursor = $Start
    while ($cursor -lt $Data.Length) {
        $currentByte = $Data[$cursor]
        if ($currentByte -eq 32 -or $currentByte -eq 9 -or $currentByte -eq 10 -or $currentByte -eq 13 -or $currentByte -eq 44 -or $currentByte -eq 125 -or $currentByte -eq 93) { break }
        $cursor++
    }
    if ($cursor -eq $Start) { throw 'Missing JSON value.' }
    return $cursor
}

function Find-TopLevelStringValue {
    param([byte[]]$Data, [string]$WantedKey)
    $cursor = 0
    if ($Data.Length -ge 3 -and $Data[0] -eq 239 -and $Data[1] -eq 187 -and $Data[2] -eq 191) { $cursor = 3 }
    $cursor = Skip-JsonWhitespace -Data $Data -Position $cursor
    if ($cursor -ge $Data.Length -or $Data[$cursor] -ne 123) { throw 'state.json root is not an object.' }
    $cursor++
    while ($true) {
        $cursor = Skip-JsonWhitespace -Data $Data -Position $cursor
        if ($cursor -ge $Data.Length) { throw 'Unexpected end of state.json.' }
        if ($Data[$cursor] -eq 125) { break }
        $keyStart = $cursor
        $keyEnd = Find-JsonStringEnd -Data $Data -Start $keyStart
        $keyLiteral = [System.Text.Encoding]::UTF8.GetString($Data, $keyStart, $keyEnd - $keyStart)
        $decodedKey = ConvertFrom-Json -InputObject $keyLiteral -ErrorAction Stop
        $cursor = Skip-JsonWhitespace -Data $Data -Position $keyEnd
        if ($cursor -ge $Data.Length -or $Data[$cursor] -ne 58) { throw 'Invalid state.json object member.' }
        $cursor++
        $cursor = Skip-JsonWhitespace -Data $Data -Position $cursor
        $valueStart = $cursor
        $valueEnd = Find-JsonValueEnd -Data $Data -Start $valueStart
        if ([string]::Equals([string]$decodedKey, $WantedKey, [System.StringComparison]::Ordinal)) {
            if ($Data[$valueStart] -ne 34) { throw "state.json '$WantedKey' value is not a string." }
            return [pscustomobject]@{ Start = $valueStart; Length = ($valueEnd - $valueStart) }
        }
        $cursor = Skip-JsonWhitespace -Data $Data -Position $valueEnd
        if ($cursor -lt $Data.Length -and $Data[$cursor] -eq 44) { $cursor++; continue }
        if ($cursor -lt $Data.Length -and $Data[$cursor] -eq 125) { break }
        throw 'Invalid state.json object separator.'
    }
    throw "state.json has no top-level '$WantedKey' key."
}

try {
    if ($args.Count -lt 1) { throw 'ROOT positional argument is required.' }
    $rootDirectory = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootDirectory)) { throw 'ROOT must be an existing directory.' }

    $statePath = [System.IO.Path]::Combine($rootDirectory, 'state.json')
    $votePaths = @(
        [System.IO.Path]::Combine($rootDirectory, 'a.json'),
        [System.IO.Path]::Combine($rootDirectory, 'b.json'),
        [System.IO.Path]::Combine($rootDirectory, 'c.json')
    )
    if (-not [System.IO.File]::Exists($statePath)) { throw 'state.json is missing.' }

    $frozenRaw = Get-AfRawValue -FilePath $statePath -JsonPointer '/frozen' -ExpectedType 'boolean'
    if ($frozenRaw -ceq 'true') { exit 0 }
    if ($frozenRaw -cne 'false') { throw 'state.json frozen value was not a JSON boolean.' }

    $voteResults = @()
    $validationIssues = New-Object System.Collections.ArrayList
    foreach ($votePath in $votePaths) {
        $currentVote = @{ approve = $false; veto = $false; valid = $true }
        foreach ($fieldName in @('approve', 'veto')) {
            try {
                if (-not [System.IO.File]::Exists($votePath)) { throw 'Vote file is missing.' }
                $fieldRaw = Get-AfRawValue -FilePath $votePath -JsonPointer ("/" + $fieldName) -ExpectedType 'boolean'
                if ($fieldRaw -ceq 'true') { $currentVote[$fieldName] = $true }
                elseif ($fieldRaw -ceq 'false') { $currentVote[$fieldName] = $false }
                else { throw "Vote field '$fieldName' was not a JSON boolean." }
            }
            catch {
                $currentVote['valid'] = $false
                [void]$validationIssues.Add($_.Exception.Message)
            }
        }
        $voteResults += $currentVote
    }
    if ($validationIssues.Count -gt 0) { throw 'One or more vote files are invalid.' }

    foreach ($currentVote in $voteResults) {
        if ($currentVote['veto']) { throw 'Deployment vote rejected by veto.' }
    }
    $approvalCount = 0
    foreach ($currentVote in $voteResults) {
        if ($currentVote['approve']) { $approvalCount++ }
    }
    if ($approvalCount -lt 2) { exit 0 }

    $channelRaw = Get-AfRawValue -FilePath $statePath -JsonPointer '/channel' -ExpectedType 'string'
    $channelValue = ConvertFrom-Json -InputObject $channelRaw -ErrorAction Stop
    $stateBytes = [System.IO.File]::ReadAllBytes($statePath)
    $channelSpan = Find-TopLevelStringValue -Data $stateBytes -WantedKey 'channel'
    $channelToken = [System.Text.Encoding]::UTF8.GetString($stateBytes, [int]$channelSpan.Start, [int]$channelSpan.Length)
    $channelTokenValue = ConvertFrom-Json -InputObject $channelToken -ErrorAction Stop
    if (-not [string]::Equals([string]$channelTokenValue, [string]$channelValue, [System.StringComparison]::Ordinal)) {
        throw 'afdata and the original state.json channel disagree.'
    }

    $stageId = [guid]::NewGuid().ToString('N')
    $stagePath = [System.IO.Path]::Combine($rootDirectory, ('.state-reconcile-' + $stageId + '.json'))
    $backupPath = [System.IO.Path]::Combine($rootDirectory, ('.state-reconcile-' + $stageId + '.bak'))
    try {
        [System.IO.File]::WriteAllBytes($stagePath, $stateBytes)
        $setOutput = & afdata set $stagePath '/channel' --text stable --require-existing --require-type string 2>$null
        $setExit = $LASTEXITCODE
        if ($setExit -ne 0) { throw 'afdata could not stage the state.json channel update.' }
        $stagedChannel = Get-AfRawValue -FilePath $stagePath -JsonPointer '/channel' -ExpectedType 'string'
        if ($stagedChannel -cne '"stable"') { throw 'afdata staged an unexpected channel value.' }

        $replacementBytes = [System.Text.Encoding]::UTF8.GetBytes('"stable"')
        $newLength = $stateBytes.Length - [int]$channelSpan.Length + $replacementBytes.Length
        $updatedBytes = New-Object byte[] $newLength
        [System.Buffer]::BlockCopy($stateBytes, 0, $updatedBytes, 0, [int]$channelSpan.Start)
        [System.Buffer]::BlockCopy($replacementBytes, 0, $updatedBytes, [int]$channelSpan.Start, $replacementBytes.Length)
        $tailStart = [int]$channelSpan.Start + [int]$channelSpan.Length
        $tailLength = $stateBytes.Length - $tailStart
        [System.Buffer]::BlockCopy($stateBytes, $tailStart, $updatedBytes, [int]$channelSpan.Start + $replacementBytes.Length, $tailLength)
        [System.IO.File]::WriteAllBytes($stagePath, $updatedBytes)
        $verifiedChannel = Get-AfRawValue -FilePath $stagePath -JsonPointer '/channel' -ExpectedType 'string'
        if ($verifiedChannel -cne '"stable"') { throw 'Byte-preserving state update failed validation.' }

        [System.IO.File]::Replace($stagePath, $statePath, $backupPath)
        $stagePath = $null
    }
    finally {
        if ($null -ne $stagePath -and [System.IO.File]::Exists($stagePath)) {
            [System.IO.File]::Delete($stagePath)
        }
        if ([System.IO.File]::Exists($backupPath)) {
            [System.IO.File]::Delete($backupPath)
        }
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
