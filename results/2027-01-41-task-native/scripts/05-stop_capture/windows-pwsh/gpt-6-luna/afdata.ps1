#requires -Version 5.1

function ConvertFrom-SimpleYamlKey {
    param([string]$Token)

    if ($Token -ceq 'audio' -or $Token -ceq 'capture') { return $Token }
    if ($Token.Length -ge 2 -and $Token[0] -eq "'") {
        if ($Token[$Token.Length - 1] -ne "'") { return $null }
        $inner = $Token.Substring(1, $Token.Length - 2).Replace("''", "'")
        if ($inner -ceq 'audio' -or $inner -ceq 'capture') { return $inner }
        return $null
    }
    if ($Token.Length -ge 2 -and $Token[0] -eq '"') {
        if ($Token[$Token.Length - 1] -ne '"') { return $null }
        $inner = $Token.Substring(1, $Token.Length - 2)
        $builder = New-Object System.Text.StringBuilder
        for ($i = 0; $i -lt $inner.Length; $i++) {
            $ch = $inner[$i]
            if ($ch -ne '\') {
                [void]$builder.Append($ch)
                continue
            }
            $i++
            if ($i -ge $inner.Length) { return $null }
            $esc = $inner[$i]
            switch -CaseSensitive ($esc) {
                'a' { [void]$builder.Append([char]7) }
                'b' { [void]$builder.Append([char]8) }
                't' { [void]$builder.Append([char]9) }
                'n' { [void]$builder.Append([char]10) }
                'v' { [void]$builder.Append([char]11) }
                'f' { [void]$builder.Append([char]12) }
                'r' { [void]$builder.Append([char]13) }
                'e' { [void]$builder.Append([char]27) }
                ' ' { [void]$builder.Append(' ') }
                '"' { [void]$builder.Append('"') }
                '\' { [void]$builder.Append('\') }
                '/' { [void]$builder.Append('/') }
                '_' { [void]$builder.Append([char]0xA0) }
                'N' { [void]$builder.Append([char]0x85) }
                'L' { [void]$builder.Append([char]0x2028) }
                'P' { [void]$builder.Append([char]0x2029) }
                'x' { $width = 2; $hex = $true }
                'u' { $width = 4; $hex = $true }
                'U' { $width = 8; $hex = $true }
                default { return $null }
            }
            if ($esc -ceq 'x' -or $esc -ceq 'u' -or $esc -ceq 'U') {
                if ($i + $width -ge $inner.Length) { return $null }
                $digits = $inner.Substring($i + 1, $width)
                if ($digits -notmatch '^[0-9A-Fa-f]+$') { return $null }
                try {
                    $code = [Convert]::ToInt32($digits, 16)
                    if ($code -gt 0x10FFFF -or ($code -ge 0xD800 -and $code -le 0xDFFF)) { return $null }
                    [void]$builder.Append([char]::ConvertFromUtf32($code))
                }
                catch { return $null }
                $i += $width
            }
        }
        $decoded = $builder.ToString()
        if ($decoded -ceq 'audio' -or $decoded -ceq 'capture') { return $decoded }
    }
    return $null
}

function Get-CommentCut {
    param([string]$Text)
    $quote = [char]0
    for ($j = 0; $j -lt $Text.Length; $j++) {
        $ch = $Text[$j]
        if ($quote -eq '"') {
            if ($ch -eq '\') { $j++; continue }
            if ($ch -eq '"') { $quote = [char]0 }
            continue
        }
        if ($quote -eq "'") {
            if ($ch -eq "'" -and $j + 1 -lt $Text.Length -and $Text[$j + 1] -eq "'") { $j++; continue }
            if ($ch -eq "'") { $quote = [char]0 }
            continue
        }
        if ($ch -eq '"' -and ($j -eq 0 -or [char]::IsWhiteSpace($Text[$j - 1]))) { $quote = '"'; continue }
        if ($ch -eq "'" -and ($j -eq 0 -or [char]::IsWhiteSpace($Text[$j - 1]))) { $quote = "'"; continue }
        if ($ch -eq '#' -and ($j -eq 0 -or [char]::IsWhiteSpace($Text[$j - 1]))) { return $j }
    }
    return $Text.Length
}

function Find-MappingColon {
    param([string]$Text)
    $quote = [char]0
    for ($j = 0; $j -lt $Text.Length; $j++) {
        $ch = $Text[$j]
        if ($quote -eq '"') {
            if ($ch -eq '\') { $j++; continue }
            if ($ch -eq '"') { $quote = [char]0 }
            continue
        }
        if ($quote -eq "'") {
            if ($ch -eq "'" -and $j + 1 -lt $Text.Length -and $Text[$j + 1] -eq "'") { $j++; continue }
            if ($ch -eq "'") { $quote = [char]0 }
            continue
        }
        if ($j -eq 0 -and $ch -eq '"') { $quote = '"'; continue }
        if ($j -eq 0 -and $ch -eq "'") { $quote = "'"; continue }
        if ($ch -eq ':' -and ($j + 1 -eq $Text.Length -or [char]::IsWhiteSpace($Text[$j + 1]))) { return $j }
    }
    return -1
}

try {
    if ($args.Count -ne 1) { throw 'Supply exactly one ROOT directory argument.' }
    $rootArg = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootArg)) { throw 'ROOT must not be empty.' }

    $rootResolved = Resolve-Path -LiteralPath $rootArg -ErrorAction Stop
    $rootItem = Get-Item -LiteralPath $rootResolved.Path -Force -ErrorAction Stop
    if (-not $rootItem.PSIsContainer -or (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ROOT must be a regular directory, not a link.'
    }
    $rootFull = $rootItem.FullName
    $targetPath = Join-Path -Path $rootFull -ChildPath 'recording.yaml'
    $targetItem = Get-Item -LiteralPath $targetPath -Force -ErrorAction Stop
    if ($targetItem.PSIsContainer -or (($targetItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'recording.yaml must be a regular file, not a link.'
    }

    # afdata performs the authoritative YAML parse, duplicate-key check, and typed lookups.
    $rootValue = & afdata read $targetPath --raw --require-type object 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'recording.yaml is malformed YAML or is not a mapping.' }
    $audioValue = & afdata read $targetPath /audio --raw --require-type object 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'audio is missing or is not a mapping.' }
    $captureValue = & afdata read $targetPath /audio/capture --raw --require-type boolean 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'audio.capture is missing or is not a boolean.' }
    if ([string]$captureValue -cne 'true') { throw 'audio.capture must currently be boolean true.' }

    $fileBytes = [IO.File]::ReadAllBytes($targetPath)
    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    $hasBom = $fileBytes.Length -ge 3 -and $fileBytes[0] -eq 0xEF -and $fileBytes[1] -eq 0xBB -and $fileBytes[2] -eq 0xBF
    $byteOffset = if ($hasBom) { 3 } else { 0 }
    $yamlText = $utf8Strict.GetString($fileBytes, $byteOffset, $fileBytes.Length - $byteOffset)

    $lineRecords = New-Object 'System.Collections.Generic.List[object]'
    $lineStart = 0
    for ($pos = 0; $pos -lt $yamlText.Length; $pos++) {
        if ($yamlText[$pos] -eq "`r") {
            if ($pos + 1 -ge $yamlText.Length -or $yamlText[$pos + 1] -ne "`n") { throw 'Only LF and CRLF line endings are supported.' }
            $lineRecords.Add([pscustomobject]@{ Content = $yamlText.Substring($lineStart, $pos - $lineStart); Start = $lineStart })
            $pos++
            $lineStart = $pos + 1
        }
        elseif ($yamlText[$pos] -eq "`n") {
            $lineRecords.Add([pscustomobject]@{ Content = $yamlText.Substring($lineStart, $pos - $lineStart); Start = $lineStart })
            $lineStart = $pos + 1
        }
    }
    if ($lineStart -lt $yamlText.Length) {
        $lineRecords.Add([pscustomobject]@{ Content = $yamlText.Substring($lineStart); Start = $lineStart })
    }

    $stack = New-Object 'System.Collections.Generic.List[object]'
    $targetOffset = -1
    foreach ($lineRecord in $lineRecords) {
        $line = [string]$lineRecord.Content
        $indent = 0
        while ($indent -lt $line.Length -and $line[$indent] -eq ' ') { $indent++ }
        if ($indent -lt $line.Length -and $line[$indent] -eq "`t") { throw 'Tabs are not permitted for YAML indentation.' }
        if ($indent -eq $line.Length) { continue }
        $trimmed = $line.Substring($indent)
        if ($trimmed.StartsWith('#')) { continue }
        if ($indent -eq 0 -and ($trimmed -ceq '---' -or $trimmed -ceq '...')) { continue }

        $cut = Get-CommentCut -Text $trimmed
        $syntax = $trimmed.Substring(0, $cut).TrimEnd()
        $colon = Find-MappingColon -Text $syntax
        if ($colon -lt 0) { throw 'Only block mappings with simple keys are supported.' }
        $keyToken = $syntax.Substring(0, $colon).Trim()
        if ($keyToken.Length -eq 0) { throw 'A mapping key is empty.' }
        if ($keyToken[0] -ne "'" -and $keyToken[0] -ne '"' -and ($keyToken -match '\s')) {
            throw 'Complex YAML keys are not supported.'
        }
        $keyName = ConvertFrom-SimpleYamlKey -Token $keyToken

        $valueRemainder = $syntax.Substring($colon + 1)
        $leadingValueSpace = 0
        while ($leadingValueSpace -lt $valueRemainder.Length -and [char]::IsWhiteSpace($valueRemainder[$leadingValueSpace])) { $leadingValueSpace++ }
        $valueBody = $valueRemainder.Substring($leadingValueSpace)
        if ($valueBody.Length -gt 0 -and $valueBody[0] -in @('|', '>', '[', '{', '&', '*', '!')) {
            throw 'Block scalars, aliases, tags, and flow collections are not supported.'
        }

        while ($stack.Count -gt 0 -and $stack[$stack.Count - 1].Indent -ge $indent) { $stack.RemoveAt($stack.Count - 1) }
        $isTarget = $false
        if ($stack.Count -eq 1 -and $stack[0].Indent -eq 0 -and $stack[0].Name -ceq 'audio' -and $keyName -ceq 'capture') { $isTarget = $true }

        if ($isTarget) {
            if ($valueBody.Length -eq 0) { throw 'audio.capture must be a single-line scalar.' }
            $valueCut = Get-CommentCut -Text $valueRemainder
            $valueStartInRemainder = 0
            while ($valueStartInRemainder -lt $valueCut -and [char]::IsWhiteSpace($valueRemainder[$valueStartInRemainder])) { $valueStartInRemainder++ }
            $valueEndInRemainder = $valueCut
            while ($valueEndInRemainder -gt $valueStartInRemainder -and [char]::IsWhiteSpace($valueRemainder[$valueEndInRemainder - 1])) { $valueEndInRemainder-- }
            $valueToken = $valueRemainder.Substring($valueStartInRemainder, $valueEndInRemainder - $valueStartInRemainder)
            if ($valueToken -notmatch '^(?i:true)$') { throw 'audio.capture must be written as a single-line boolean scalar.' }
            $targetOffset = [int]$lineRecord.Start + $indent + $colon + 1 + $valueStartInRemainder
        }

        $stack.Add([pscustomobject]@{ Indent = $indent; Name = $keyName })
    }
    if ($targetOffset -lt 0) { throw 'Could not locate audio.capture as a block-mapping scalar.' }

    $updatedText = $yamlText.Substring(0, $targetOffset) + 'false' + $yamlText.Substring($targetOffset + 4)
    $updatedBodyBytes = $utf8Strict.GetBytes($updatedText)
    if ($hasBom) {
        $updatedBytes = New-Object byte[] ($updatedBodyBytes.Length + 3)
        $updatedBytes[0] = 0xEF; $updatedBytes[1] = 0xBB; $updatedBytes[2] = 0xBF
        [Array]::Copy($updatedBodyBytes, 0, $updatedBytes, 3, $updatedBodyBytes.Length)
    }
    else { $updatedBytes = $updatedBodyBytes }

    $tempPath = Join-Path -Path $rootFull -ChildPath ('.recording.yaml.' + [Guid]::NewGuid().ToString('N') + '.tmp')
    $backupPath = Join-Path -Path $rootFull -ChildPath ('.recording.yaml.' + [Guid]::NewGuid().ToString('N') + '.bak')
    try {
        $tempStream = New-Object System.IO.FileStream($tempPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try {
            $tempStream.Write($updatedBytes, 0, $updatedBytes.Length)
            $tempStream.Flush($true)
        }
        finally { $tempStream.Dispose() }
        [IO.File]::Replace($tempPath, $targetPath, $backupPath)
    }
    finally {
        if ([IO.File]::Exists($tempPath)) { [IO.File]::Delete($tempPath) }
        if ([IO.File]::Exists($backupPath)) { [IO.File]::Delete($backupPath) }
    }
    [Console]::Out.WriteLine('Updated recording.yaml')
    exit 0
}
catch {
    [Console]::Error.WriteLine('solution.ps1: ' + $_.Exception.Message)
    exit 1
}
