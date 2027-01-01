# Standalone Windows PowerShell 5.1 script.
# Positional argument: ROOT
# Reads and updates ROOT/ticket.json only.

$exitCode = 1
$fileStream = $null

function Skip-JsonWhitespace {
    param([hashtable]$Ctx)

    $textValue = [string]$Ctx['Text']
    $textLength = [int]$Ctx['Length']
    $position = [int]$Ctx['Pos']

    while ($position -lt $textLength) {
        $codePoint = [int]$textValue[$position]
        if ($codePoint -eq 32 -or $codePoint -eq 9 -or $codePoint -eq 10 -or $codePoint -eq 13) {
            $position = $position + 1
        }
        else {
            break
        }
    }

    $Ctx['Pos'] = $position
}

function Read-JsonStringToken {
    param([hashtable]$Ctx)

    $textValue = [string]$Ctx['Text']
    $textLength = [int]$Ctx['Length']
    $position = [int]$Ctx['Pos']

    if ($position -ge $textLength -or [int]$textValue[$position] -ne 34) {
        throw 'Expected a JSON string.'
    }

    $tokenStart = $position
    $position = $position + 1
    $builder = New-Object System.Text.StringBuilder

    while ($true) {
        if ($position -ge $textLength) {
            throw 'Unterminated JSON string.'
        }

        $codePoint = [int]$textValue[$position]

        if ($codePoint -eq 34) {
            $position = $position + 1
            break
        }

        if ($codePoint -eq 92) {
            $position = $position + 1
            if ($position -ge $textLength) {
                throw 'Incomplete JSON escape.'
            }

            $escapeCode = [int]$textValue[$position]
            if ($escapeCode -eq 34) {
                [void]$builder.Append([char]34)
                $position = $position + 1
            }
            elseif ($escapeCode -eq 92) {
                [void]$builder.Append([char]92)
                $position = $position + 1
            }
            elseif ($escapeCode -eq 47) {
                [void]$builder.Append([char]47)
                $position = $position + 1
            }
            elseif ($escapeCode -eq 98) {
                [void]$builder.Append([char]8)
                $position = $position + 1
            }
            elseif ($escapeCode -eq 102) {
                [void]$builder.Append([char]12)
                $position = $position + 1
            }
            elseif ($escapeCode -eq 110) {
                [void]$builder.Append([char]10)
                $position = $position + 1
            }
            elseif ($escapeCode -eq 114) {
                [void]$builder.Append([char]13)
                $position = $position + 1
            }
            elseif ($escapeCode -eq 116) {
                [void]$builder.Append([char]9)
                $position = $position + 1
            }
            elseif ($escapeCode -eq 117) {
                if ($position + 4 -ge $textLength) {
                    throw 'Incomplete Unicode escape.'
                }

                $unicodeValue = 0
                $hexOffset = 1
                while ($hexOffset -le 4) {
                    $hexCode = [int]$textValue[$position + $hexOffset]
                    $digitValue = -1
                    if ($hexCode -ge 48 -and $hexCode -le 57) {
                        $digitValue = $hexCode - 48
                    }
                    elseif ($hexCode -ge 65 -and $hexCode -le 70) {
                        $digitValue = $hexCode - 55
                    }
                    elseif ($hexCode -ge 97 -and $hexCode -le 102) {
                        $digitValue = $hexCode - 87
                    }

                    if ($digitValue -lt 0) {
                        throw 'Invalid Unicode escape.'
                    }

                    $unicodeValue = ($unicodeValue * 16) + $digitValue
                    $hexOffset = $hexOffset + 1
                }

                [void]$builder.Append([char]$unicodeValue)
                $position = $position + 5
            }
            else {
                throw 'Invalid JSON escape.'
            }
        }
        elseif ($codePoint -lt 32) {
            throw 'Unescaped control character in JSON string.'
        }
        else {
            [void]$builder.Append([char]$codePoint)
            $position = $position + 1
        }
    }

    $tokenEnd = $position
    $Ctx['Pos'] = $position
    return @{
        Kind = 'String'
        Start = $tokenStart
        End = $tokenEnd
        Decoded = $builder.ToString()
    }
}

function Read-JsonNumberToken {
    param([hashtable]$Ctx)

    $textValue = [string]$Ctx['Text']
    $textLength = [int]$Ctx['Length']
    $position = [int]$Ctx['Pos']
    $tokenStart = $position

    if ($position -lt $textLength -and [int]$textValue[$position] -eq 45) {
        $position = $position + 1
    }

    if ($position -ge $textLength) {
        throw 'Incomplete JSON number.'
    }

    $firstDigit = [int]$textValue[$position]
    if ($firstDigit -eq 48) {
        $position = $position + 1
        if ($position -lt $textLength) {
            $nextCode = [int]$textValue[$position]
            if ($nextCode -ge 48 -and $nextCode -le 57) {
                throw 'Leading zero in JSON number.'
            }
        }
    }
    elseif ($firstDigit -ge 49 -and $firstDigit -le 57) {
        $position = $position + 1
        while ($position -lt $textLength) {
            $digitCode = [int]$textValue[$position]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $position = $position + 1
            }
            else {
                break
            }
        }
    }
    else {
        throw 'Invalid JSON number.'
    }

    if ($position -lt $textLength -and [int]$textValue[$position] -eq 46) {
        $position = $position + 1
        if ($position -ge $textLength) {
            throw 'Incomplete JSON fraction.'
        }

        $fractionCode = [int]$textValue[$position]
        if ($fractionCode -lt 48 -or $fractionCode -gt 57) {
            throw 'Invalid JSON fraction.'
        }

        while ($position -lt $textLength) {
            $digitCode = [int]$textValue[$position]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $position = $position + 1
            }
            else {
                break
            }
        }
    }

    if ($position -lt $textLength) {
        $exponentCode = [int]$textValue[$position]
        if ($exponentCode -eq 101 -or $exponentCode -eq 69) {
            $position = $position + 1
            if ($position -lt $textLength) {
                $signCode = [int]$textValue[$position]
                if ($signCode -eq 43 -or $signCode -eq 45) {
                    $position = $position + 1
                }
            }

            if ($position -ge $textLength) {
                throw 'Incomplete JSON exponent.'
            }

            $exponentDigit = [int]$textValue[$position]
            if ($exponentDigit -lt 48 -or $exponentDigit -gt 57) {
                throw 'Invalid JSON exponent.'
            }

            while ($position -lt $textLength) {
                $digitCode = [int]$textValue[$position]
                if ($digitCode -ge 48 -and $digitCode -le 57) {
                    $position = $position + 1
                }
                else {
                    break
                }
            }
        }
    }

    $tokenEnd = $position
    $Ctx['Pos'] = $position
    return @{
        Kind = 'Number'
        Start = $tokenStart
        End = $tokenEnd
    }
}

function Read-JsonObject {
    param(
        [hashtable]$Ctx,
        [int]$Depth
    )

    $textValue = [string]$Ctx['Text']
    $textLength = [int]$Ctx['Length']
    $position = [int]$Ctx['Pos']

    if ($position -ge $textLength -or [int]$textValue[$position] -ne 123) {
        throw 'Expected a JSON object.'
    }

    $tokenStart = $position
    $position = $position + 1
    $Ctx['Pos'] = $position

    $members = New-Object System.Collections.ArrayList
    $seenKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)

    Skip-JsonWhitespace -Ctx $Ctx
    $position = [int]$Ctx['Pos']
    if ($position -lt $textLength -and [int]$textValue[$position] -eq 125) {
        $position = $position + 1
        $Ctx['Pos'] = $position
        return @{
            Kind = 'Object'
            Start = $tokenStart
            End = $position
            Members = $members
        }
    }

    while ($true) {
        Skip-JsonWhitespace -Ctx $Ctx
        $position = [int]$Ctx['Pos']
        if ($position -ge $textLength -or [int]$textValue[$position] -ne 34) {
            throw 'Expected a JSON object key.'
        }

        $keyNode = Read-JsonStringToken -Ctx $Ctx
        $keyStart = [int]$keyNode['Start']
        $keyEnd = [int]$keyNode['End']
        $keyRaw = $textValue.Substring($keyStart, $keyEnd - $keyStart)
        $keyDecoded = [string]$keyNode['Decoded']

        if (-not $seenKeys.Add($keyDecoded)) {
            throw 'Duplicate JSON object key.'
        }

        Skip-JsonWhitespace -Ctx $Ctx
        $position = [int]$Ctx['Pos']
        if ($position -ge $textLength -or [int]$textValue[$position] -ne 58) {
            throw 'Expected a colon after a JSON object key.'
        }

        $Ctx['Pos'] = $position + 1
        $valueNode = Read-JsonValue -Ctx $Ctx -Depth ($Depth + 1)
        [void]$members.Add(@{
            Key = $keyDecoded
            KeyRaw = $keyRaw
            Value = $valueNode
        })

        Skip-JsonWhitespace -Ctx $Ctx
        $position = [int]$Ctx['Pos']
        if ($position -ge $textLength) {
            throw 'Unterminated JSON object.'
        }

        $separatorCode = [int]$textValue[$position]
        if ($separatorCode -eq 44) {
            $Ctx['Pos'] = $position + 1
            continue
        }

        if ($separatorCode -eq 125) {
            $position = $position + 1
            $Ctx['Pos'] = $position
            break
        }

        throw 'Expected a comma or closing brace in JSON object.'
    }

    return @{
        Kind = 'Object'
        Start = $tokenStart
        End = $position
        Members = $members
    }
}

function Read-JsonArray {
    param(
        [hashtable]$Ctx,
        [int]$Depth
    )

    $textValue = [string]$Ctx['Text']
    $textLength = [int]$Ctx['Length']
    $position = [int]$Ctx['Pos']

    if ($position -ge $textLength -or [int]$textValue[$position] -ne 91) {
        throw 'Expected a JSON array.'
    }

    $tokenStart = $position
    $position = $position + 1
    $Ctx['Pos'] = $position

    $items = New-Object System.Collections.ArrayList

    Skip-JsonWhitespace -Ctx $Ctx
    $position = [int]$Ctx['Pos']
    if ($position -lt $textLength -and [int]$textValue[$position] -eq 93) {
        $position = $position + 1
        $Ctx['Pos'] = $position
        return @{
            Kind = 'Array'
            Start = $tokenStart
            End = $position
            Items = $items
        }
    }

    while ($true) {
        $itemNode = Read-JsonValue -Ctx $Ctx -Depth ($Depth + 1)
        [void]$items.Add($itemNode)

        Skip-JsonWhitespace -Ctx $Ctx
        $position = [int]$Ctx['Pos']
        if ($position -ge $textLength) {
            throw 'Unterminated JSON array.'
        }

        $separatorCode = [int]$textValue[$position]
        if ($separatorCode -eq 44) {
            $Ctx['Pos'] = $position + 1
            continue
        }

        if ($separatorCode -eq 93) {
            $position = $position + 1
            $Ctx['Pos'] = $position
            break
        }

        throw 'Expected a comma or closing bracket in JSON array.'
    }

    return @{
        Kind = 'Array'
        Start = $tokenStart
        End = $position
        Items = $items
    }
}

function Read-JsonValue {
    param(
        [hashtable]$Ctx,
        [int]$Depth
    )

    if ($Depth -gt 256) {
        throw 'JSON nesting is too deep.'
    }

    Skip-JsonWhitespace -Ctx $Ctx

    $textValue = [string]$Ctx['Text']
    $textLength = [int]$Ctx['Length']
    $position = [int]$Ctx['Pos']

    if ($position -ge $textLength) {
        throw 'Unexpected end of JSON input.'
    }

    $codePoint = [int]$textValue[$position]

    if ($codePoint -eq 123) {
        return Read-JsonObject -Ctx $Ctx -Depth $Depth
    }

    if ($codePoint -eq 91) {
        return Read-JsonArray -Ctx $Ctx -Depth $Depth
    }

    if ($codePoint -eq 34) {
        return Read-JsonStringToken -Ctx $Ctx
    }

    if ($codePoint -eq 45 -or ($codePoint -ge 48 -and $codePoint -le 57)) {
        return Read-JsonNumberToken -Ctx $Ctx
    }

    if ($codePoint -eq 116) {
        if ($position + 4 -le $textLength -and [string]::CompareOrdinal($textValue, $position, 'true', 0, 4) -eq 0) {
            $tokenEnd = $position + 4
            $Ctx['Pos'] = $tokenEnd
            return @{
                Kind = 'Bool'
                Start = $position
                End = $tokenEnd
                Value = $true
            }
        }
        throw 'Invalid JSON literal.'
    }

    if ($codePoint -eq 102) {
        if ($position + 5 -le $textLength -and [string]::CompareOrdinal($textValue, $position, 'false', 0, 5) -eq 0) {
            $tokenEnd = $position + 5
            $Ctx['Pos'] = $tokenEnd
            return @{
                Kind = 'Bool'
                Start = $position
                End = $tokenEnd
                Value = $false
            }
        }
        throw 'Invalid JSON literal.'
    }

    if ($codePoint -eq 110) {
        if ($position + 4 -le $textLength -and [string]::CompareOrdinal($textValue, $position, 'null', 0, 4) -eq 0) {
            $tokenEnd = $position + 4
            $Ctx['Pos'] = $tokenEnd
            return @{
                Kind = 'Null'
                Start = $position
                End = $tokenEnd
                Value = $null
            }
        }
        throw 'Invalid JSON literal.'
    }

    throw 'Invalid JSON value.'
}

function Parse-JsonDocument {
    param([string]$TextValue)

    $Ctx = @{
        Text = $TextValue
        Length = $TextValue.Length
        Pos = 0
    }

    Skip-JsonWhitespace -Ctx $Ctx
    if ([int]$Ctx['Pos'] -ge [int]$Ctx['Length']) {
        throw 'Empty JSON input.'
    }

    $rootNode = Read-JsonValue -Ctx $Ctx -Depth 0

    Skip-JsonWhitespace -Ctx $Ctx
    if ([int]$Ctx['Pos'] -ne [int]$Ctx['Length']) {
        throw 'Trailing data after JSON value.'
    }

    return $rootNode
}

function Test-OrdinalStringEqual {
    param(
        [string]$LeftValue,
        [string]$RightValue
    )

    return [string]::Equals($LeftValue, $RightValue, [System.StringComparison]::Ordinal)
}

try {
    if ($args.Count -ne 1) {
        throw 'Exactly one ROOT argument is required.'
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) {
        throw 'ROOT argument is empty.'
    }

    $rootFullPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootFullPath)) {
        throw 'ROOT is not an existing directory.'
    }

    $rootAttributes = [System.IO.File]::GetAttributes($rootFullPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $rootInfo = New-Object System.IO.DirectoryInfo -ArgumentList $rootFullPath
    if (-not [string]::IsNullOrEmpty([string]$rootInfo.LinkType)) {
        throw 'ROOT must not be a link.'
    }

    $ticketPath = [System.IO.Path]::Combine($rootFullPath, 'ticket.json')
    if (-not [System.IO.File]::Exists($ticketPath)) {
        throw 'ticket.json is missing.'
    }

    $ticketAttributes = [System.IO.File]::GetAttributes($ticketPath)
    if (($ticketAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'ticket.json is not a regular file.'
    }
    if (($ticketAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ticket.json must not be a link.'
    }

    $ticketInfo = New-Object System.IO.FileInfo -ArgumentList $ticketPath
    if (-not [string]::IsNullOrEmpty([string]$ticketInfo.LinkType)) {
        throw 'ticket.json must not be a link.'
    }

    $fileStream = [System.IO.File]::Open(
        $ticketPath,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::ReadWrite,
        [System.IO.FileShare]::None
    )

    $streamLength = $fileStream.Length
    if ($streamLength -gt [int]::MaxValue) {
        throw 'ticket.json is too large.'
    }

    $byteCount = [int]$streamLength
    $inputBytes = New-Object byte[] $byteCount
    $bytesRead = 0
    while ($bytesRead -lt $byteCount) {
        $readCount = $fileStream.Read($inputBytes, $bytesRead, $byteCount - $bytesRead)
        if ($readCount -le 0) {
            throw 'Unexpected end while reading ticket.json.'
        }
        $bytesRead = $bytesRead + $readCount
    }

    $utf8Encoding = New-Object System.Text.UTF8Encoding -ArgumentList $false, $true

    $hasUtf8Bom = $false
    if ($inputBytes.Length -ge 3) {
        if ($inputBytes[0] -eq [byte]239 -and $inputBytes[1] -eq [byte]187 -and $inputBytes[2] -eq [byte]191) {
            $hasUtf8Bom = $true
        }
    }

    $payloadOffset = 0
    if ($hasUtf8Bom) {
        $payloadOffset = 3
    }

    $jsonText = $utf8Encoding.GetString($inputBytes, $payloadOffset, $inputBytes.Length - $payloadOffset)
    $rootNode = Parse-JsonDocument -TextValue $jsonText

    if (-not (Test-OrdinalStringEqual ([string]$rootNode['Kind']) 'Object')) {
        throw 'ticket.json top level must be a JSON object.'
    }

    $members = $rootNode['Members']
    $approvedFound = $false
    $approvedValue = $false
    $stateFound = $false
    $stateNode = $null
    $historyFound = $false
    $historyNode = $null

    foreach ($member in $members) {
        $memberKey = [string]$member['Key']
        $memberValue = $member['Value']

        if (Test-OrdinalStringEqual $memberKey 'approved') {
            $approvedFound = $true
            if (-not (Test-OrdinalStringEqual ([string]$memberValue['Kind']) 'Bool')) {
                throw 'approved must be boolean true.'
            }
            if ([bool]$memberValue['Value'] -ne $true) {
                throw 'approved must be boolean true.'
            }
            $approvedValue = $true
        }
        elseif (Test-OrdinalStringEqual $memberKey 'state') {
            $stateFound = $true
            $stateNode = $memberValue
        }
        elseif (Test-OrdinalStringEqual $memberKey 'history') {
            $historyFound = $true
            $historyNode = $memberValue
        }
    }

    if (-not $approvedFound -or -not $approvedValue) {
        throw 'approved must be boolean true.'
    }

    if (-not $stateFound) {
        throw 'state is required.'
    }

    if (-not (Test-OrdinalStringEqual ([string]$stateNode['Kind']) 'String')) {
        throw 'state must be a string.'
    }

    if (-not (Test-OrdinalStringEqual ([string]$stateNode['Decoded']) 'ready')) {
        throw 'state must equal ready.'
    }

    if (-not $historyFound) {
        throw 'history is required.'
    }

    if (-not (Test-OrdinalStringEqual ([string]$historyNode['Kind']) 'Array')) {
        throw 'history must be an array.'
    }

    $outputBuilder = New-Object System.Text.StringBuilder
    [void]$outputBuilder.Append('{')
    $firstOutputMember = $true

    foreach ($member in $members) {
        $memberKey = [string]$member['Key']
        if (Test-OrdinalStringEqual $memberKey 'draft') {
            continue
        }

        if (-not $firstOutputMember) {
            [void]$outputBuilder.Append(',')
        }
        $firstOutputMember = $false

        $keyRaw = [string]$member['KeyRaw']
        [void]$outputBuilder.Append($keyRaw)
        [void]$outputBuilder.Append(':')

        if (Test-OrdinalStringEqual $memberKey 'state') {
            [void]$outputBuilder.Append('"active"')
        }
        elseif (Test-OrdinalStringEqual $memberKey 'history') {
            [void]$outputBuilder.Append('[')
            $historyItems = $historyNode['Items']
            $historyCount = $historyItems.Count
            $itemIndex = 0
            while ($itemIndex -lt $historyCount) {
                if ($itemIndex -gt 0) {
                    [void]$outputBuilder.Append(',')
                }

                $itemNode = $historyItems[$itemIndex]
                $itemStart = [int]$itemNode['Start']
                $itemEnd = [int]$itemNode['End']
                $itemRaw = $jsonText.Substring($itemStart, $itemEnd - $itemStart)
                [void]$outputBuilder.Append($itemRaw)
                $itemIndex = $itemIndex + 1
            }

            if ($historyCount -gt 0) {
                [void]$outputBuilder.Append(',')
            }
            [void]$outputBuilder.Append('"active"]')
        }
        else {
            $memberValue = $member['Value']
            $valueStart = [int]$memberValue['Start']
            $valueEnd = [int]$memberValue['End']
            $valueRaw = $jsonText.Substring($valueStart, $valueEnd - $valueStart)
            [void]$outputBuilder.Append($valueRaw)
        }
    }

    [void]$outputBuilder.Append('}')
    $outputJson = $outputBuilder.ToString()
    $outputBody = $utf8Encoding.GetBytes($outputJson)

    if ($hasUtf8Bom) {
        $outputBytes = New-Object byte[] ($outputBody.Length + 3)
        $outputBytes[0] = [byte]239
        $outputBytes[1] = [byte]187
        $outputBytes[2] = [byte]191
        [System.Array]::Copy($outputBody, 0, $outputBytes, 3, $outputBody.Length)
    }
    else {
        $outputBytes = $outputBody
    }

    $fileStream.Position = 0
    $fileStream.SetLength(0)
    $fileStream.Write($outputBytes, 0, $outputBytes.Length)
    $fileStream.Flush($true)

    if ($fileStream.Length -ne $outputBytes.Length) {
        throw 'Failed to write the complete ticket.json output.'
    }

    $fileStream.Dispose()
    $fileStream = $null
    $exitCode = 0
}
catch {
    try {
        [Console]::Error.WriteLine('Error: ' + $_.Exception.Message)
    }
    catch {
    }
    $exitCode = 1
}
finally {
    if ($null -ne $fileStream) {
        try {
            $fileStream.Dispose()
        }
        catch {
            $exitCode = 1
        }
    }
}

exit $exitCode
