$ErrorActionPreference = 'Stop'

function Get-CommentlessLine([string]$LineText) {
    $quoteMode = ''
    $escaped = $false
    $quoteAllowed = $true
    $scanIndex = 0
    while ($scanIndex -lt $LineText.Length) {
        $charValue = $LineText[$scanIndex]
        if ($quoteMode -eq 'double') {
            if ($escaped) { $escaped = $false }
            elseif ($charValue -eq '\') { $escaped = $true }
            elseif ($charValue -eq '"') { $quoteMode = '' }
        }
        elseif ($quoteMode -eq 'single') {
            if ($charValue -eq "'") {
                if (($scanIndex + 1) -lt $LineText.Length -and $LineText[$scanIndex + 1] -eq "'") { $scanIndex++ }
                else { $quoteMode = '' }
            }
        }
        else {
            if ($charValue -eq '"' -and $quoteAllowed) { $quoteMode = 'double'; $quoteAllowed = $false }
            elseif ($charValue -eq "'" -and $quoteAllowed) { $quoteMode = 'single'; $quoteAllowed = $false }
            elseif ($charValue -eq '#' -and ($scanIndex -eq 0 -or [char]::IsWhiteSpace($LineText[$scanIndex - 1]))) {
                return $LineText.Substring(0, $scanIndex).TrimEnd(' ', "`t")
            }
            elseif ($charValue -eq ':' -and (($scanIndex + 1) -eq $LineText.Length -or [char]::IsWhiteSpace($LineText[$scanIndex + 1]))) { $quoteAllowed = $true }
            elseif (-not [char]::IsWhiteSpace($charValue)) { $quoteAllowed = $false }
        }
        $scanIndex++
    }
    if ($quoteMode -ne '') { throw 'Malformed YAML: unterminated quoted scalar.' }
    return $LineText.TrimEnd(' ', "`t")
}

function Convert-YamlQuoted([string]$TextValue) {
    if ($TextValue.Length -lt 2) { throw 'Malformed YAML quoted scalar.' }
    if ($TextValue[0] -eq "'") {
        if ($TextValue[$TextValue.Length - 1] -ne "'") { throw 'Malformed YAML quoted scalar.' }
        $innerValue = $TextValue.Substring(1, $TextValue.Length - 2)
        $builder = [System.Text.StringBuilder]::new()
        $quoteIndex = 0
        while ($quoteIndex -lt $innerValue.Length) {
            if ($innerValue[$quoteIndex] -eq "'") {
                if (($quoteIndex + 1) -ge $innerValue.Length -or $innerValue[$quoteIndex + 1] -ne "'") { throw 'Malformed YAML single-quoted scalar.' }
                [void]$builder.Append("'")
                $quoteIndex += 2
            }
            else { [void]$builder.Append($innerValue[$quoteIndex]); $quoteIndex++ }
        }
        return $builder.ToString()
    }
    if ($TextValue[0] -ne '"' -or $TextValue[$TextValue.Length - 1] -ne '"') { throw 'Malformed YAML quoted scalar.' }
    $insideValue = $TextValue.Substring(1, $TextValue.Length - 2)
    $builder = [System.Text.StringBuilder]::new()
    $escapeIndex = 0
    while ($escapeIndex -lt $insideValue.Length) {
        $currentChar = $insideValue[$escapeIndex]
        if ($currentChar -ne '\') { [void]$builder.Append($currentChar); $escapeIndex++; continue }
        $escapeIndex++
        if ($escapeIndex -ge $insideValue.Length) { throw 'Malformed YAML escape.' }
        $escapeChar = $insideValue[$escapeIndex]
        $escapeIndex++
        switch -CaseSensitive ($escapeChar) {
            '0' { [void]$builder.Append([char]0) }
            'a' { [void]$builder.Append([char]7) }
            'b' { [void]$builder.Append([char]8) }
            't' { [void]$builder.Append([char]9) }
            'n' { [void]$builder.Append([char]10) }
            'v' { [void]$builder.Append([char]11) }
            'f' { [void]$builder.Append([char]12) }
            'r' { [void]$builder.Append([char]13) }
            'e' { [void]$builder.Append([char]27) }
            '"' { [void]$builder.Append('"') }
            '/' { [void]$builder.Append('/') }
            '\' { [void]$builder.Append('\') }
            'N' { [void]$builder.Append([char]0x85) }
            '_' { [void]$builder.Append([char]0xA0) }
            'L' { [void]$builder.Append([char]0x2028) }
            'P' { [void]$builder.Append([char]0x2029) }
            'x' { $hexDigits = 2 }
            'u' { $hexDigits = 4 }
            'U' { $hexDigits = 8 }
            default { throw 'Malformed YAML escape.' }
        }
        if ($escapeChar -eq 'x' -or $escapeChar -eq 'u' -or $escapeChar -eq 'U') {
            if (($escapeIndex + $hexDigits) -gt $insideValue.Length) { throw 'Malformed YAML Unicode escape.' }
            $hexText = $insideValue.Substring($escapeIndex, $hexDigits)
            if ($hexText -notmatch '\A[0-9A-Fa-f]+\z') { throw 'Malformed YAML Unicode escape.' }
            $codePoint = [Convert]::ToInt32($hexText, 16)
            if ($escapeChar -eq 'U') {
                if ($codePoint -gt 0x10FFFF -or ($codePoint -ge 0xD800 -and $codePoint -le 0xDFFF)) { throw 'Invalid YAML code point.' }
                [void]$builder.Append([char]::ConvertFromUtf32($codePoint))
            }
            else { [void]$builder.Append([char]$codePoint) }
            $escapeIndex += $hexDigits
        }
    }
    return $builder.ToString()
}

function Convert-YamlKey([string]$KeyText) {
    $trimmedKey = $KeyText.Trim(' ', "`t")
    if ($trimmedKey.Length -eq 0) { throw 'Malformed YAML: empty mapping key.' }
    if ($trimmedKey[0] -eq "'" -or $trimmedKey[0] -eq '"') {
        $decodedKey = Convert-YamlQuoted $trimmedKey
        if ($trimmedKey[0] -eq "'") {
            $closeCount = 0
            for ($keyScan = 0; $keyScan -lt $trimmedKey.Length; $keyScan++) {
                if ($trimmedKey[$keyScan] -eq "'") {
                    if (($keyScan + 1) -lt $trimmedKey.Length -and $trimmedKey[$keyScan + 1] -eq "'") { $keyScan++ }
                    else { $closeCount++; if ($keyScan -ne ($trimmedKey.Length - 1)) { throw 'Malformed YAML key.' } }
                }
            }
        }
        else {
            $keyEscaped = $false
            $closingFound = $false
            for ($keyScan = 1; $keyScan -lt $trimmedKey.Length; $keyScan++) {
                if ($keyEscaped) { $keyEscaped = $false }
                elseif ($trimmedKey[$keyScan] -eq '\') { $keyEscaped = $true }
                elseif ($trimmedKey[$keyScan] -eq '"') { $closingFound = ($keyScan -eq ($trimmedKey.Length - 1)); break }
            }
            if (-not $closingFound) { throw 'Malformed YAML key.' }
        }
        return $decodedKey
    }
    if ($trimmedKey -match '\A[\[\]{}&,*!|>#%@`].*') { throw 'Malformed YAML plain key.' }
    if ($trimmedKey -match '\A(?:-|\?|:)(?:\s|\z)') { throw 'Malformed YAML plain key.' }
    if ($trimmedKey -match ':\s') { throw 'Malformed YAML plain key.' }
    return $trimmedKey
}

function Convert-YamlScalar([string]$ScalarText, [int]$AbsoluteStart) {
    $valueText = $ScalarText.Trim(' ', "`t")
    $leadingCount = $ScalarText.Length - $ScalarText.TrimStart(' ', "`t").Length
    if ($valueText.Length -eq 0) { return [pscustomobject]@{ Kind = 'null'; Value = $null; Start = $AbsoluteStart } }
    if ($valueText[0] -eq "'" -or $valueText[0] -eq '"') {
        $decodedValue = Convert-YamlQuoted $valueText
        if ($valueText[0] -eq "'") {
            $closingPosition = -1
            for ($valueScan = 1; $valueScan -lt $valueText.Length; $valueScan++) {
                if ($valueText[$valueScan] -eq "'") {
                    if (($valueScan + 1) -lt $valueText.Length -and $valueText[$valueScan + 1] -eq "'") { $valueScan++ }
                    else { $closingPosition = $valueScan; break }
                }
            }
        }
        else {
            $closingPosition = -1
            $valueEscaped = $false
            for ($valueScan = 1; $valueScan -lt $valueText.Length; $valueScan++) {
                if ($valueEscaped) { $valueEscaped = $false }
                elseif ($valueText[$valueScan] -eq '\') { $valueEscaped = $true }
                elseif ($valueText[$valueScan] -eq '"') { $closingPosition = $valueScan; break }
            }
        }
        if ($closingPosition -ne ($valueText.Length - 1)) { throw 'Malformed YAML: characters after quoted scalar.' }
        return [pscustomobject]@{ Kind = 'string'; Value = $decodedValue; Start = ($AbsoluteStart + $leadingCount) }
    }
    if ($valueText[0] -match '[&*!|>{\[\],%@`]') { throw 'Unsupported or malformed YAML scalar.' }
    if ($valueText -match '\A(?:-|\?|:)(?:\s|\z)') { throw 'Malformed YAML plain scalar.' }
    if ($valueText -match ':\s') { throw 'Malformed YAML plain scalar.' }
    if ($valueText -ceq 'true') { return [pscustomobject]@{ Kind = 'boolean'; Value = $true; Start = ($AbsoluteStart + $leadingCount) } }
    if ($valueText -ceq 'false') { return [pscustomobject]@{ Kind = 'boolean'; Value = $false; Start = ($AbsoluteStart + $leadingCount) } }
    if ($valueText -cmatch '\A(?:null|Null|NULL|~)\z') { return [pscustomobject]@{ Kind = 'null'; Value = $null; Start = ($AbsoluteStart + $leadingCount) } }
    if ($valueText -match '\A[-+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][-+]?[0-9]+)?\z') { return [pscustomobject]@{ Kind = 'number'; Value = $valueText; Start = ($AbsoluteStart + $leadingCount) } }
    return [pscustomobject]@{ Kind = 'string'; Value = $valueText; Start = ($AbsoluteStart + $leadingCount) }
}

function Find-YamlColon([string]$EntryText) {
    $quoteMode = ''
    $escaped = $false
    $quoteAllowed = $true
    for ($colonIndex = 0; $colonIndex -lt $EntryText.Length; $colonIndex++) {
        $charValue = $EntryText[$colonIndex]
        if ($quoteMode -eq 'double') {
            if ($escaped) { $escaped = $false }
            elseif ($charValue -eq '\') { $escaped = $true }
            elseif ($charValue -eq '"') { $quoteMode = '' }
        }
        elseif ($quoteMode -eq 'single') {
            if ($charValue -eq "'") {
                if (($colonIndex + 1) -lt $EntryText.Length -and $EntryText[$colonIndex + 1] -eq "'") { $colonIndex++ }
                else { $quoteMode = '' }
            }
        }
        else {
            if ($charValue -eq '"' -and $quoteAllowed) { $quoteMode = 'double'; $quoteAllowed = $false }
            elseif ($charValue -eq "'" -and $quoteAllowed) { $quoteMode = 'single'; $quoteAllowed = $false }
            elseif ($charValue -eq ':' -and (($colonIndex + 1) -eq $EntryText.Length -or [char]::IsWhiteSpace($EntryText[$colonIndex + 1]))) { return $colonIndex }
            elseif (-not [char]::IsWhiteSpace($charValue)) { $quoteAllowed = $false }
        }
    }
    return -1
}

try {
    if ($args.Count -lt 1) { throw 'Usage: solution.ps1 ROOT' }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootArgument)) { throw 'ROOT must be a directory.' }
    $rootResolved = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootResolved)) { throw 'ROOT directory does not exist.' }
    $recordingPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootResolved, 'recording.yaml'))
    if (-not $recordingPath.StartsWith($rootResolved.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid input path.' }
    if (-not [System.IO.File]::Exists($recordingPath)) { throw 'recording.yaml is missing.' }
    $fileInfo = [System.IO.FileInfo]::new($recordingPath)
    if (-not $fileInfo.Exists -or ($fileInfo.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0) { throw 'recording.yaml is not a regular file.' }

    $originalBytes = [System.IO.File]::ReadAllBytes($recordingPath)
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $yamlText = $strictUtf8.GetString($originalBytes)
    $lineList = [System.Collections.Generic.List[object]]::new()
    $lineStart = 0
    $textIndex = 0
    while ($textIndex -lt $yamlText.Length) {
        if ($yamlText[$textIndex] -eq "`n") {
            $lineEnd = $textIndex
            if ($lineEnd -gt $lineStart -and $yamlText[$lineEnd - 1] -eq "`r") { $lineEnd-- }
            $lineList.Add([pscustomobject]@{ Text = $yamlText.Substring($lineStart, $lineEnd - $lineStart); Start = $lineStart })
            $lineStart = $textIndex + 1
        }
        elseif ($yamlText[$textIndex] -eq "`r" -and (($textIndex + 1) -ge $yamlText.Length -or $yamlText[$textIndex + 1] -ne "`n")) { throw 'Malformed YAML: unsupported line ending.' }
        $textIndex++
    }
    if ($lineStart -lt $yamlText.Length) { $lineList.Add([pscustomobject]@{ Text = $yamlText.Substring($lineStart); Start = $lineStart }) }
    elseif ($yamlText.Length -eq 0) { throw 'Malformed YAML: empty document.' }

    $rootMap = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    $frames = [System.Collections.Generic.List[object]]::new()
    $frames.Add([pscustomobject]@{ Indent = -1; Map = $rootMap; Pending = $null })
    $documentStarted = $false
    $documentEnded = $false
    foreach ($lineRecord in $lineList) {
        $sourceLine = [string]$lineRecord.Text
        $bomAdjustment = 0
        if ($lineRecord.Start -eq 0 -and $sourceLine.Length -gt 0 -and $sourceLine[0] -eq [char]0xFEFF) { $sourceLine = $sourceLine.Substring(1); $bomAdjustment = 1 }
        $indentSize = 0
        while ($indentSize -lt $sourceLine.Length -and $sourceLine[$indentSize] -eq ' ') { $indentSize++ }
        if ($indentSize -lt $sourceLine.Length -and $sourceLine[$indentSize] -eq "`t") { throw 'Malformed YAML: tabs cannot indent mappings.' }
        $lineBody = $sourceLine.Substring($indentSize)
        if ($lineBody.Length -eq 0 -or $lineBody.StartsWith('#')) { continue }
        $markerText = Get-CommentlessLine $lineBody
        if ($markerText.Length -eq 0) { continue }
        if ($documentEnded) { throw 'Malformed YAML: content after document end.' }
        if ($markerText -eq '---') {
            if ($documentStarted -or $rootMap.Count -ne 0) { throw 'Malformed YAML document marker.' }
            $documentStarted = $true
            continue
        }
        if ($markerText -eq '...') {
            if ($rootMap.Count -eq 0) { throw 'Malformed YAML document end.' }
            $documentEnded = $true
            continue
        }
        $documentStarted = $true
        $createdChild = $false
        while ($frames[$frames.Count - 1].Pending -ne $null) {
            $parentFrame = $frames[$frames.Count - 1]
            if ($indentSize -gt $parentFrame.Indent) {
                $childMap = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
                $parentFrame.Map[$parentFrame.Pending] = $childMap
                $parentFrame.Pending = $null
                $frames.Add([pscustomobject]@{ Indent = $indentSize; Map = $childMap; Pending = $null })
                $createdChild = $true
                break
            }
            $parentFrame.Pending = $null
        }
        while ($frames.Count -gt 1 -and $indentSize -lt $frames[$frames.Count - 1].Indent) { $frames.RemoveAt($frames.Count - 1) }
        $activeFrame = $frames[$frames.Count - 1]
        if ($indentSize -lt $activeFrame.Indent) { throw 'Malformed YAML indentation.' }
        if ($activeFrame.Map -eq $rootMap) {
            if ($indentSize -ne 0) { throw 'Malformed YAML indentation.' }
        }
        elseif ($indentSize -gt $activeFrame.Indent -and -not $createdChild) { throw 'Unexpected YAML indentation.' }
        if ($indentSize -ne $activeFrame.Indent -and $activeFrame.Map -ne $rootMap -and -not $createdChild) { throw 'Malformed YAML indentation.' }

        $commentless = Get-CommentlessLine $lineBody
        if ($commentless.Length -eq 0) { continue }
        $colonPosition = Find-YamlColon $commentless
        if ($colonPosition -lt 0) { throw 'Malformed YAML mapping entry.' }
        $keyValue = Convert-YamlKey $commentless.Substring(0, $colonPosition)
        if ($activeFrame.Map.ContainsKey($keyValue)) { throw 'Duplicate YAML mapping key.' }
        $tailText = $commentless.Substring($colonPosition + 1)
        $valueStart = [int]$lineRecord.Start + $bomAdjustment + $indentSize + $colonPosition + 1
        if ($tailText.Trim(' ', "`t").Length -eq 0) {
            $activeFrame.Map.Add($keyValue, $null)
            $activeFrame.Pending = $keyValue
        }
        else {
            $scalarNode = Convert-YamlScalar $tailText $valueStart
            $activeFrame.Map.Add($keyValue, $scalarNode)
        }
    }
    while ($frames.Count -gt 1) {
        $lastFrame = $frames[$frames.Count - 1]
        if ($lastFrame.Pending -ne $null) { $lastFrame.Pending = $null }
        $frames.RemoveAt($frames.Count - 1)
    }

    if (-not $rootMap.ContainsKey('audio')) { throw 'Required audio.capture field is missing.' }
    $audioNode = $rootMap['audio']
    if ($null -eq $audioNode -or -not ($audioNode -is [System.Collections.Generic.Dictionary[string,object]])) { throw 'audio must be a mapping.' }
    if (-not $audioNode.ContainsKey('capture')) { throw 'Required audio.capture field is missing.' }
    $captureNode = $audioNode['capture']
    if ($null -eq $captureNode -or $captureNode.Kind -ne 'boolean') { throw 'audio.capture must be a boolean.' }
    if ($captureNode.Value -ne $true) { throw 'audio.capture is already false.' }
    if ($yamlText.Substring([int]$captureNode.Start, 4) -cne 'true') { throw 'Malformed target scalar.' }

    $byteOffset = $strictUtf8.GetByteCount($yamlText.Substring(0, [int]$captureNode.Start))
    $newBytes = [byte[]]::new($originalBytes.Length + 1)
    if ($byteOffset -gt 0) { [System.Array]::Copy($originalBytes, 0, $newBytes, 0, $byteOffset) }
    $falseBytes = [System.Text.Encoding]::ASCII.GetBytes('false')
    [System.Array]::Copy($falseBytes, 0, $newBytes, $byteOffset, $falseBytes.Length)
    $tailLength = $originalBytes.Length - $byteOffset - 4
    if ($tailLength -gt 0) { [System.Array]::Copy($originalBytes, $byteOffset + 4, $newBytes, $byteOffset + 5, $tailLength) }
    [System.IO.File]::WriteAllBytes($recordingPath, $newBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
