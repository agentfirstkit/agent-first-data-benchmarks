# Standalone Windows PowerShell 5.1 handoff staging script.

function Skip-JsonWhitespace {
    while ($script:jsonPosition -lt $script:jsonText.Length) {
        $whiteChar = $script:jsonText[$script:jsonPosition]
        if (($whiteChar -eq ' ') -or ($whiteChar -eq "`t") -or ($whiteChar -eq "`r") -or ($whiteChar -eq "`n")) {
            $script:jsonPosition = $script:jsonPosition + 1
        }
        else {
            break
        }
    }
}

function Read-StrictJsonString {
    if (($script:jsonPosition -ge $script:jsonText.Length) -or ($script:jsonText[$script:jsonPosition] -ne '"')) {
        throw 'Invalid JSON string.'
    }

    $script:jsonPosition = $script:jsonPosition + 1
    $decoded = New-Object System.Text.StringBuilder
    while ($script:jsonPosition -lt $script:jsonText.Length) {
        $stringChar = $script:jsonText[$script:jsonPosition]
        $charCode = [int]$stringChar
        if ($stringChar -eq '"') {
            $script:jsonPosition = $script:jsonPosition + 1
            return $decoded.ToString()
        }
        if ($charCode -lt 0x20) {
            throw 'Invalid control character in JSON string.'
        }
        if ($stringChar -ne '\') {
            [void]$decoded.Append($stringChar)
            $script:jsonPosition = $script:jsonPosition + 1
            continue
        }

        $script:jsonPosition = $script:jsonPosition + 1
        if ($script:jsonPosition -ge $script:jsonText.Length) {
            throw 'Incomplete JSON escape.'
        }
        $escapeChar = $script:jsonText[$script:jsonPosition]
        switch -CaseSensitive ([string]$escapeChar) {
            '"' { [void]$decoded.Append('"'); $script:jsonPosition = $script:jsonPosition + 1; continue }
            '\' { [void]$decoded.Append('\'); $script:jsonPosition = $script:jsonPosition + 1; continue }
            '/' { [void]$decoded.Append('/'); $script:jsonPosition = $script:jsonPosition + 1; continue }
            'b' { [void]$decoded.Append([char]8); $script:jsonPosition = $script:jsonPosition + 1; continue }
            'f' { [void]$decoded.Append([char]12); $script:jsonPosition = $script:jsonPosition + 1; continue }
            'n' { [void]$decoded.Append("`n"); $script:jsonPosition = $script:jsonPosition + 1; continue }
            'r' { [void]$decoded.Append("`r"); $script:jsonPosition = $script:jsonPosition + 1; continue }
            't' { [void]$decoded.Append("`t"); $script:jsonPosition = $script:jsonPosition + 1; continue }
            'u' {
                if (($script:jsonPosition + 4) -ge $script:jsonText.Length) {
                    throw 'Incomplete JSON Unicode escape.'
                }
                $hexText = $script:jsonText.Substring($script:jsonPosition + 1, 4)
                if ($hexText -notmatch '\A[0-9A-Fa-f]{4}\z') {
                    throw 'Invalid JSON Unicode escape.'
                }
                $unicodeValue = [Convert]::ToInt32($hexText, 16)
                [void]$decoded.Append([char]$unicodeValue)
                $script:jsonPosition = $script:jsonPosition + 5
                continue
            }
            default { throw 'Invalid JSON escape.' }
        }
    }
    throw 'Unterminated JSON string.'
}

function Read-StrictJsonValue {
    Skip-JsonWhitespace
    if ($script:jsonPosition -ge $script:jsonText.Length) {
        throw 'Missing JSON value.'
    }

    $valueChar = $script:jsonText[$script:jsonPosition]
    if ($valueChar -eq '"') {
        $stringValue = Read-StrictJsonString
        return [pscustomobject]@{ Kind = 'string'; Value = $stringValue }
    }
    if ($valueChar -eq '{') {
        $null = Read-StrictJsonObject
        return [pscustomobject]@{ Kind = 'object'; Value = $null }
    }
    if ($valueChar -eq '[') {
        $script:jsonPosition = $script:jsonPosition + 1
        Skip-JsonWhitespace
        if (($script:jsonPosition -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonPosition] -eq ']')) {
            $script:jsonPosition = $script:jsonPosition + 1
            return [pscustomobject]@{ Kind = 'array'; Value = $null }
        }
        while ($true) {
            $null = Read-StrictJsonValue
            Skip-JsonWhitespace
            if ($script:jsonPosition -ge $script:jsonText.Length) { throw 'Unterminated JSON array.' }
            if ($script:jsonText[$script:jsonPosition] -eq ',') {
                $script:jsonPosition = $script:jsonPosition + 1
                Skip-JsonWhitespace
                continue
            }
            if ($script:jsonText[$script:jsonPosition] -eq ']') {
                $script:jsonPosition = $script:jsonPosition + 1
                break
            }
            throw 'Invalid JSON array separator.'
        }
        return [pscustomobject]@{ Kind = 'array'; Value = $null }
    }

    foreach ($literal in @(@('true', $true), @('false', $false), @('null', $null))) {
        $literalText = [string]$literal[0]
        if (($script:jsonPosition + $literalText.Length) -le $script:jsonText.Length) {
            if ([string]::CompareOrdinal($script:jsonText.Substring($script:jsonPosition, $literalText.Length), $literalText) -eq 0) {
                $script:jsonPosition = $script:jsonPosition + $literalText.Length
                if ($literalText -eq 'null') { return [pscustomobject]@{ Kind = 'null'; Value = $null } }
                return [pscustomobject]@{ Kind = 'boolean'; Value = [bool]$literal[1] }
            }
        }
    }

    $numberStart = $script:jsonPosition
    if ($script:jsonText[$script:jsonPosition] -eq '-') {
        $script:jsonPosition = $script:jsonPosition + 1
        if ($script:jsonPosition -ge $script:jsonText.Length) { throw 'Invalid JSON number.' }
    }
    $integerCharCode = [int][char]$script:jsonText[$script:jsonPosition]
    if ($integerCharCode -eq 48) {
        $script:jsonPosition = $script:jsonPosition + 1
    }
    elseif (($integerCharCode -ge 49) -and ($integerCharCode -le 57)) {
        while ($script:jsonPosition -lt $script:jsonText.Length) {
            $digitCode = [int][char]$script:jsonText[$script:jsonPosition]
            if (($digitCode -lt 48) -or ($digitCode -gt 57)) { break }
            $script:jsonPosition = $script:jsonPosition + 1
        }
    }
    else {
        throw 'Invalid JSON value.'
    }
    if (($script:jsonPosition -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonPosition] -eq '.')) {
        $script:jsonPosition = $script:jsonPosition + 1
        if ($script:jsonPosition -ge $script:jsonText.Length) { throw 'Invalid JSON fraction.' }
        $fractionDigitCode = [int][char]$script:jsonText[$script:jsonPosition]
        if (($fractionDigitCode -lt 48) -or ($fractionDigitCode -gt 57)) { throw 'Invalid JSON fraction.' }
        while ($script:jsonPosition -lt $script:jsonText.Length) {
            $digitCode = [int][char]$script:jsonText[$script:jsonPosition]
            if (($digitCode -lt 48) -or ($digitCode -gt 57)) { break }
            $script:jsonPosition = $script:jsonPosition + 1
        }
    }
    if (($script:jsonPosition -lt $script:jsonText.Length) -and (([int][char]$script:jsonText[$script:jsonPosition] -eq 101) -or ([int][char]$script:jsonText[$script:jsonPosition] -eq 69))) {
        $script:jsonPosition = $script:jsonPosition + 1
        if (($script:jsonPosition -lt $script:jsonText.Length) -and (($script:jsonText[$script:jsonPosition] -eq '+') -or ($script:jsonText[$script:jsonPosition] -eq '-'))) {
            $script:jsonPosition = $script:jsonPosition + 1
        }
        if ($script:jsonPosition -ge $script:jsonText.Length) { throw 'Invalid JSON exponent.' }
        $exponentDigitCode = [int][char]$script:jsonText[$script:jsonPosition]
        if (($exponentDigitCode -lt 48) -or ($exponentDigitCode -gt 57)) { throw 'Invalid JSON exponent.' }
        while ($script:jsonPosition -lt $script:jsonText.Length) {
            $digitCode = [int][char]$script:jsonText[$script:jsonPosition]
            if (($digitCode -lt 48) -or ($digitCode -gt 57)) { break }
            $script:jsonPosition = $script:jsonPosition + 1
        }
    }
    return [pscustomobject]@{ Kind = 'number'; Value = $script:jsonText.Substring($numberStart, $script:jsonPosition - $numberStart) }
}

function Read-StrictJsonObject {
    if (($script:jsonPosition -ge $script:jsonText.Length) -or ($script:jsonText[$script:jsonPosition] -ne '{')) {
        throw 'JSON top-level value must be an object.'
    }
    $script:jsonPosition = $script:jsonPosition + 1
    $entries = New-Object 'System.Collections.Generic.List[object]'
    Skip-JsonWhitespace
    if (($script:jsonPosition -lt $script:jsonText.Length) -and ($script:jsonText[$script:jsonPosition] -eq '}')) {
        $script:jsonPosition = $script:jsonPosition + 1
        return ,$entries
    }
    while ($true) {
        Skip-JsonWhitespace
        $keyText = Read-StrictJsonString
        Skip-JsonWhitespace
        if (($script:jsonPosition -ge $script:jsonText.Length) -or ($script:jsonText[$script:jsonPosition] -ne ':')) { throw 'Missing JSON object colon.' }
        $script:jsonPosition = $script:jsonPosition + 1
        $propertyValue = Read-StrictJsonValue
        $entries.Add([pscustomobject]@{ Key = $keyText; Node = $propertyValue })
        Skip-JsonWhitespace
        if ($script:jsonPosition -ge $script:jsonText.Length) { throw 'Unterminated JSON object.' }
        if ($script:jsonText[$script:jsonPosition] -eq ',') {
            $script:jsonPosition = $script:jsonPosition + 1
            continue
        }
        if ($script:jsonText[$script:jsonPosition] -eq '}') {
            $script:jsonPosition = $script:jsonPosition + 1
            break
        }
        throw 'Invalid JSON object separator.'
    }
    return ,$entries
}

function Read-JsonObjectFile {
    param([string]$FilePath)

    $utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)
    $script:jsonText = [System.IO.File]::ReadAllText($FilePath, $utf8Strict)
    $script:jsonPosition = 0
    Skip-JsonWhitespace
    $objectEntries = Read-StrictJsonObject
    Skip-JsonWhitespace
    if ($script:jsonPosition -ne $script:jsonText.Length) { throw 'Trailing content after JSON value.' }
    return ,$objectEntries
}

function Find-JsonField {
    param(
        [System.Collections.Generic.List[object]]$Entries,
        [string]$FieldName
    )
    foreach ($entry in $Entries) {
        if ([string]::Equals([string]$entry.Key, $FieldName, [System.StringComparison]::Ordinal)) {
            return $entry.Node
        }
    }
    return $null
}

try {
    if ($args.Count -lt 1) { throw 'ROOT argument is required.' }
    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) { throw 'ROOT directory does not exist.' }

    $requestPath = [System.IO.Path]::Combine($rootPath, 'request.json')
    $requestEntries = Read-JsonObjectFile -FilePath $requestPath
    $sendNode = Find-JsonField -Entries $requestEntries -FieldName 'send'
    if (($null -eq $sendNode) -or ($sendNode.Kind -ne 'boolean') -or ($sendNode.Value -isnot [bool])) {
        throw 'request.json must contain a boolean send field.'
    }
    if (-not $sendNode.Value) { exit 0 }

    $laneNode = Find-JsonField -Entries $requestEntries -FieldName 'lane'
    if (($null -eq $laneNode) -or ($laneNode.Kind -ne 'string') -or ($laneNode.Value -isnot [string])) {
        throw 'A sent request must contain a string lane field.'
    }
    if ([string]::Equals($laneNode.Value, 'fast', [System.StringComparison]::Ordinal)) {
        $approvalPath = [System.IO.Path]::Combine($rootPath, 'approval.json')
        $approvalEntries = Read-JsonObjectFile -FilePath $approvalPath
        $approvedNode = Find-JsonField -Entries $approvalEntries -FieldName 'approved'
        if (($null -eq $approvedNode) -or ($approvedNode.Kind -ne 'boolean') -or ($approvedNode.Value -isnot [bool]) -or (-not $approvedNode.Value)) {
            throw 'Fast requests require approved=true.'
        }
        $selectedLane = 'fast'
    }
    elseif ([string]::Equals($laneNode.Value, 'slow', [System.StringComparison]::Ordinal)) {
        $selectedLane = 'slow'
    }
    else {
        throw 'lane must be exactly fast or slow.'
    }

    $lanePath = [System.IO.Path]::Combine($rootPath, $selectedLane)
    $outPath = [System.IO.Path]::Combine($rootPath, 'out')
    if (-not [System.IO.Directory]::Exists($lanePath)) { throw 'Selected lane directory does not exist.' }
    if (-not [System.IO.Directory]::Exists($outPath)) { throw 'out directory does not exist.' }

    $infoPath = [System.IO.Path]::Combine($lanePath, 'info.json')
    $infoEntries = Read-JsonObjectFile -FilePath $infoPath
    $readyNode = Find-JsonField -Entries $infoEntries -FieldName 'ready'
    if (($null -eq $readyNode) -or ($readyNode.Kind -ne 'boolean') -or ($readyNode.Value -isnot [bool]) -or (-not $readyNode.Value)) {
        throw 'Selected lane must have ready=true.'
    }

    $payloadSource = [System.IO.Path]::Combine($lanePath, 'payload.bin')
    $receiptSource = [System.IO.Path]::Combine($lanePath, 'receipt.txt')
    $payloadDestination = [System.IO.Path]::Combine($outPath, 'payload.bin')
    $receiptDestination = [System.IO.Path]::Combine($outPath, 'receipt.txt')

    foreach ($sourcePath in @($payloadSource, $receiptSource)) {
        if (-not [System.IO.File]::Exists($sourcePath)) { throw 'A required payload source file is missing or not a regular file.' }
        $sourceAttributes = [System.IO.File]::GetAttributes($sourcePath)
        if (($sourceAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or
            ($sourceAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
            ($sourceAttributes -band [System.IO.FileAttributes]::Device) -ne 0) {
            throw 'A required payload source is not a regular file.'
        }
    }

    foreach ($destinationPath in @($payloadDestination, $receiptDestination)) {
        if ([System.IO.File]::Exists($destinationPath) -or [System.IO.Directory]::Exists($destinationPath)) {
            throw 'A handoff destination already exists.'
        }
    }

    $payloadBytes = [System.IO.File]::ReadAllBytes($payloadSource)
    $receiptBytes = [System.IO.File]::ReadAllBytes($receiptSource)

    [System.IO.File]::WriteAllBytes($payloadDestination, $payloadBytes)
    [System.IO.File]::WriteAllBytes($receiptDestination, $receiptBytes)
    exit 0
}
catch {
    [System.Console]::Error.WriteLine('Invalid input or staging failure.')
    exit 1
}
