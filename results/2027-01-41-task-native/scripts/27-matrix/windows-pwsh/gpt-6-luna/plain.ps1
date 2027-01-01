$ErrorActionPreference = 'Stop'

function Stop-Invalid([string]$Message) {
    throw [System.InvalidOperationException]::new($Message)
}

function Test-ScalarSyntax([string]$Value, [int]$LineNumber) {
    if ($Value.Length -eq 0) { Stop-Invalid "Empty scalar on line $LineNumber." }
    $first = $Value[0]
    if ($first -eq '"') {
        $position = 1
        $closed = $false
        while ($position -lt $Value.Length) {
            $character = $Value[$position]
            if ($character -eq '"') { $closed = $true; $position++; break }
            if ($character -eq "\") {
                $position++
                if ($position -ge $Value.Length) { Stop-Invalid "Malformed quoted scalar on line $LineNumber." }
                $escapeCharacter = $Value[$position]
                if ('0abtnvfre"/\N_LP'.IndexOf($escapeCharacter) -lt 0) {
                    if ($escapeCharacter -eq 'x') { $digitCount = 2 }
                    elseif ($escapeCharacter -eq 'u') { $digitCount = 4 }
                    elseif ($escapeCharacter -eq 'U') { $digitCount = 8 }
                    else { Stop-Invalid "Malformed escape on line $LineNumber." }
                    if ($position + $digitCount -ge $Value.Length) { Stop-Invalid "Malformed escape on line $LineNumber." }
                    for ($digitIndex = 1; $digitIndex -le $digitCount; $digitIndex++) {
                        if ([char]::IsDigit($Value[$position + $digitIndex]) -eq $false -and
                            ($Value[$position + $digitIndex] -lt 'a' -or $Value[$position + $digitIndex] -gt 'f') -and
                            ($Value[$position + $digitIndex] -lt 'A' -or $Value[$position + $digitIndex] -gt 'F')) {
                            Stop-Invalid "Malformed escape on line $LineNumber."
                        }
                    }
                    $position += $digitCount
                }
            }
            $position++
        }
        if (-not $closed) { Stop-Invalid "Unclosed quoted scalar on line $LineNumber." }
        while ($position -lt $Value.Length -and $Value[$position] -eq ' ') { $position++ }
        if ($position -lt $Value.Length -and $Value[$position] -ne '#') { Stop-Invalid "Trailing text after quoted scalar on line $LineNumber." }
        if ($position -lt $Value.Length -and $position -gt 0 -and $Value[$position - 1] -ne ' ') { Stop-Invalid "Malformed comment on line $LineNumber." }
        return
    }
    if ($first -eq "'") {
        $position = 1
        $closed = $false
        while ($position -lt $Value.Length) {
            if ($Value[$position] -eq "'") {
                if ($position + 1 -lt $Value.Length -and $Value[$position + 1] -eq "'") { $position += 2; continue }
                $closed = $true; $position++; break
            }
            $position++
        }
        if (-not $closed) { Stop-Invalid "Unclosed quoted scalar on line $LineNumber." }
        while ($position -lt $Value.Length -and $Value[$position] -eq ' ') { $position++ }
        if ($position -lt $Value.Length -and $Value[$position] -ne '#') { Stop-Invalid "Trailing text after quoted scalar on line $LineNumber." }
        if ($position -lt $Value.Length -and $position -gt 0 -and $Value[$position - 1] -ne ' ') { Stop-Invalid "Malformed comment on line $LineNumber." }
        return
    }
    if ($first -eq '&' -or $first -eq '*' -or $first -eq '!' -or $first -eq '|' -or $first -eq '>' -or
        $first -eq '[' -or $first -eq ']' -or $first -eq '{' -or $first -eq '}' -or $first -eq ',' -or $first -eq '%' -or $first -eq '@' -or $first -eq '`' -or
        (($first -eq '-' -or $first -eq '?') -and ($Value.Length -eq 1 -or $Value[1] -eq ' '))) {
        Stop-Invalid "Unsupported or malformed scalar on line $LineNumber."
    }
    if ($Value.Contains("`t") -or $Value.Contains("`r") -or $Value.Contains("`n")) { Stop-Invalid "Malformed scalar on line $LineNumber." }
    $commentPosition = -1
    for ($scanPosition = 0; $scanPosition -lt $Value.Length; $scanPosition++) {
        if ($Value[$scanPosition] -eq '#' -and ($scanPosition -eq 0 -or $Value[$scanPosition - 1] -eq ' ')) { $commentPosition = $scanPosition; break }
    }
    $plainEnd = $Value.Length
    if ($commentPosition -ge 0) {
        if ($commentPosition -eq 0) { Stop-Invalid "Malformed scalar on line $LineNumber." }
        $plainEnd = $commentPosition
    }
    while ($plainEnd -gt 0 -and $Value[$plainEnd - 1] -eq ' ') { $plainEnd-- }
    if ($plainEnd -eq 0) { Stop-Invalid "Missing scalar on line $LineNumber." }
    $plainContent = $Value.Substring(0, $plainEnd)
    if ($plainContent -match '(^|\s)[\[\]{}&,*!|>](?=\s|$)' -or $plainContent -match ':(\s|$)' -or $plainContent.Contains(': ')) { Stop-Invalid "Unsupported or malformed scalar on line $LineNumber." }
}

try {
    if ($args.Count -lt 1) { Stop-Invalid 'ROOT is required.' }
    $rootInput = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootInput)) { Stop-Invalid 'ROOT must be a directory path.' }
    $rootPath = [System.IO.Path]::GetFullPath($rootInput)
    if (-not [System.IO.Directory]::Exists($rootPath)) { Stop-Invalid 'ROOT does not exist or is not a directory.' }
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Stop-Invalid 'ROOT must not be a link.' }

    $yamlPath = [System.IO.Path]::Combine($rootPath, 'build.yaml')
    if (-not [System.IO.File]::Exists($yamlPath)) { Stop-Invalid 'build.yaml is missing.' }
    $fileAttributes = [System.IO.File]::GetAttributes($yamlPath)
    if (($fileAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or ($fileAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Stop-Invalid 'build.yaml must be a regular, non-link file.' }

    $originalBytes = [System.IO.File]::ReadAllBytes($yamlPath)
    $hasBom = $originalBytes.Length -ge 3 -and $originalBytes[0] -eq 0xEF -and $originalBytes[1] -eq 0xBB -and $originalBytes[2] -eq 0xBF
    $byteOffset = 0
    if ($hasBom) { $byteOffset = 3 }
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    try { $yamlText = $strictUtf8.GetString($originalBytes, $byteOffset, $originalBytes.Length - $byteOffset) }
    catch { Stop-Invalid 'build.yaml is not valid UTF-8.' }
    for ($characterIndex = 0; $characterIndex -lt $yamlText.Length; $characterIndex++) {
        $characterCode = [int]$yamlText[$characterIndex]
        if (($characterCode -lt 0x20 -and $characterCode -ne 0x0A -and $characterCode -ne 0x0D) -or ($characterCode -ge 0x7F -and $characterCode -le 0x9F)) {
            Stop-Invalid 'build.yaml contains a forbidden control character.'
        }
    }

    $lineRecords = New-Object 'System.Collections.Generic.List[object]'
    $lineStart = 0
    $lineNumber = 1
    $cursor = 0
    while ($cursor -lt $yamlText.Length) {
        if ($yamlText[$cursor] -eq "`n") {
            $lineRecords.Add([pscustomobject]@{ Start = $lineStart; Length = $cursor - $lineStart; Number = $lineNumber })
            $cursor++; $lineStart = $cursor; $lineNumber++; continue
        }
        if ($yamlText[$cursor] -eq "`r") {
            if ($cursor + 1 -ge $yamlText.Length -or $yamlText[$cursor + 1] -ne "`n") { Stop-Invalid "Bare CR on line $lineNumber." }
            $lineRecords.Add([pscustomobject]@{ Start = $lineStart; Length = $cursor - $lineStart; Number = $lineNumber })
            $cursor += 2; $lineStart = $cursor; $lineNumber++; continue
        }
        $cursor++
    }
    if ($lineStart -lt $yamlText.Length) {
        $lineRecords.Add([pscustomobject]@{ Start = $lineStart; Length = $yamlText.Length - $lineStart; Number = $lineNumber })
    }
    if ($yamlText.Length -eq 0) { Stop-Invalid 'build.yaml is empty.' }

    $mapStack = New-Object 'System.Collections.Generic.List[object]'
    $mapStack.Add([pscustomobject]@{ Indent = 0; Path = @(); Keys = (New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)) })
    $pendingIndent = -1
    $pendingPath = @()
    $targetCount = 0
    $targetStart = -1

    foreach ($lineRecord in $lineRecords) {
        $lineText = $yamlText.Substring($lineRecord.Start, $lineRecord.Length)
        if ($lineText -match "`t") { Stop-Invalid "Tabs are not allowed on line $($lineRecord.Number)." }
        $indent = 0
        while ($indent -lt $lineText.Length -and $lineText[$indent] -eq ' ') { $indent++ }
        if ($indent -eq $lineText.Length -or $lineText[$indent] -eq '#') { continue }

        if ($mapStack.Count -eq 0) { Stop-Invalid "Invalid indentation on line $($lineRecord.Number)." }
        $topFrame = $mapStack[$mapStack.Count - 1]
        if ($indent -gt $topFrame.Indent) {
            if ($pendingIndent -lt 0 -or $indent -le $pendingIndent) { Stop-Invalid "Unexpected indentation on line $($lineRecord.Number)." }
            $parentEntryPath = $pendingPath
            $newFrame = [pscustomobject]@{ Indent = $indent; Path = $parentEntryPath; Keys = (New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)) }
            $mapStack.Add($newFrame)
            $topFrame = $newFrame
            $pendingIndent = -1
        } else {
            while ($mapStack.Count -gt 1 -and $indent -lt $mapStack[$mapStack.Count - 1].Indent) { $mapStack.RemoveAt($mapStack.Count - 1) }
            $topFrame = $mapStack[$mapStack.Count - 1]
            if ($indent -ne $topFrame.Indent) { Stop-Invalid "Inconsistent indentation on line $($lineRecord.Number)." }
            if ($pendingIndent -ge 0 -and $indent -gt $pendingIndent) { Stop-Invalid "Malformed nested mapping on line $($lineRecord.Number)." }
            $pendingIndent = -1
        }

        $entryText = $lineText.Substring($indent)
        $entryMatch = [System.Text.RegularExpressions.Regex]::Match($entryText, '^([A-Za-z0-9_-]+):(\s|$)(.*)$')
        if (-not $entryMatch.Success) { Stop-Invalid "Expected a simple mapping entry on line $($lineRecord.Number)." }
        $keyName = $entryMatch.Groups[1].Value
        $afterColon = $entryMatch.Groups[3].Value
        if (-not $topFrame.Keys.Add($keyName)) { Stop-Invalid "Duplicate key '$keyName' on line $($lineRecord.Number)." }
        $entryPath = @($topFrame.Path) + @($keyName)

        $valuePart = $afterColon
        $leadingValueSpaces = 0
        while ($leadingValueSpaces -lt $valuePart.Length -and $valuePart[$leadingValueSpaces] -eq ' ') { $leadingValueSpaces++ }
        $trimmedValue = $valuePart.Substring($leadingValueSpaces)
        $hasScalar = $trimmedValue.Length -gt 0 -and -not $trimmedValue.StartsWith('#')
        if (-not $hasScalar) {
            $pendingIndent = $indent
            $pendingPath = $entryPath
            if ($entryPath.Count -eq 5 -and $entryPath[0] -ceq 'jobs' -and $entryPath[1] -ceq 'test' -and $entryPath[2] -ceq 'strategy' -and $entryPath[3] -ceq 'matrix' -and $entryPath[4] -ceq 'retry') {
                Stop-Invalid 'The required retry value must be the integer scalar 2.'
            }
            continue
        }

        $rawValue = $trimmedValue
        Test-ScalarSyntax $rawValue $lineRecord.Number
        if ($entryPath.Count -eq 5 -and $entryPath[0] -ceq 'jobs' -and $entryPath[1] -ceq 'test' -and $entryPath[2] -ceq 'strategy' -and $entryPath[3] -ceq 'matrix' -and $entryPath[4] -ceq 'retry') {
            if (-not [System.Text.RegularExpressions.Regex]::IsMatch($rawValue, '^2(?: +#.*)? *$')) { Stop-Invalid 'The required retry value must be exactly the integer scalar 2.' }
            $targetCount++
            $targetStart = $lineRecord.Start + $indent + $keyName.Length + 2 + $leadingValueSpaces
        }
    }
    if ($targetCount -ne 1) { Stop-Invalid 'The required jobs.test.strategy.matrix.retry entry is missing.' }

    $replacementText = $yamlText.Substring(0, $targetStart) + '3' + $yamlText.Substring($targetStart + 1)
    $replacementBody = $strictUtf8.GetBytes($replacementText)
    if ($hasBom) {
        $finalBytes = New-Object byte[] ($replacementBody.Length + 3)
        $finalBytes[0] = 0xEF; $finalBytes[1] = 0xBB; $finalBytes[2] = 0xBF
        [System.Array]::Copy($replacementBody, 0, $finalBytes, 3, $replacementBody.Length)
    } else { $finalBytes = $replacementBody }

    [System.IO.File]::WriteAllBytes($yamlPath, $finalBytes)
    exit 0
} catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
