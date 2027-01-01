$ErrorActionPreference = 'Stop'

function Get-CommentStart([string]$Text) {
    $quoteMode = [char]0
    $index = 0
    while ($index -lt $Text.Length) {
        $character = $Text[$index]
        if ($quoteMode -eq '"') {
            if ($character -eq '\') { $index++; continue }
            if ($character -eq '"') { $quoteMode = [char]0 }
        }
        elseif ($quoteMode -eq "'") {
            if (($character -eq "'") -and ($index + 1 -lt $Text.Length) -and ($Text[$index + 1] -eq "'")) { $index += 2; continue }
            if ($character -eq "'") { $quoteMode = [char]0 }
        }
        else {
            if ($character -eq '"' -or $character -eq "'") { $quoteMode = $character }
            elseif ($character -eq '#' -and ($index -eq 0 -or [char]::IsWhiteSpace($Text[$index - 1]))) { return $index }
        }
        $index++
    }
    return $Text.Length
}

try {
    if ($args.Count -ne 1) { throw 'Exactly one ROOT argument is required.' }
    $rootInput = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootInput)) { throw 'ROOT must be a directory path.' }
    $rootPath = [IO.Path]::GetFullPath($rootInput)
    $rootItem = Get-Item -LiteralPath $rootPath -Force
    if (-not $rootItem.PSIsContainer -or (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) { throw 'ROOT must be a regular directory, not a link.' }

    $targetPath = [IO.Path]::GetFullPath([IO.Path]::Combine($rootPath, 'build.yaml'))
    if (-not $targetPath.StartsWith($rootPath.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { throw 'Target path is outside ROOT.' }
    $targetItem = Get-Item -LiteralPath $targetPath -Force
    if ($targetItem.PSIsContainer -or (($targetItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) { throw 'build.yaml must be a regular file, not a link.' }

    $originalBytes = [IO.File]::ReadAllBytes($targetPath)
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $strictUtf8.GetString($originalBytes)
    $parseText = $text
    $charBase = 0
    if ($parseText.Length -gt 0 -and $parseText[0] -eq [char]0xFEFF) { $parseText = $parseText.Substring(1); $charBase = 1 }
    if ($parseText.Contains("`r") -and [regex]::IsMatch($parseText, "`r(?!`n)")) { throw 'Only LF and CRLF line endings are supported.' }

    $rootNode = [pscustomobject]@{ key = ''; parent = $null; path = @(); keyMap = [System.Collections.Hashtable]::new([StringComparer]::Ordinal); childIndent = 0; isEmpty = $false }
    $levels = New-Object System.Collections.ArrayList
    [void]$levels.Add($rootNode)
    $nodes = New-Object System.Collections.ArrayList
    $previousNode = $null
    $previousIndent = -1
    $lineStart = 0
    $lineNumber = 0

    while ($lineStart -lt $parseText.Length) {
        $lineNumber++
        $lfPosition = $parseText.IndexOf("`n", $lineStart)
        if ($lfPosition -lt 0) { $contentEnd = $parseText.Length; $nextStart = $parseText.Length }
        else { $contentEnd = $lfPosition; $nextStart = $lfPosition + 1 }
        if ($contentEnd -gt $lineStart -and $parseText[$contentEnd - 1] -eq "`r") { $contentEnd-- }
        $line = $parseText.Substring($lineStart, $contentEnd - $lineStart)
        if ($line.Contains("`t")) { throw "Tabs are not supported (line $lineNumber)." }
        $indent = 0
        while ($indent -lt $line.Length -and $line[$indent] -eq ' ') { $indent++ }
        if ($indent -lt $line.Length -and $line[$indent] -ne '#') {
            $lineBody = $line.Substring($indent)
            $entryMatch = [regex]::Match($lineBody, '^([A-Za-z0-9_.-]+):(.*)$')
            if (-not $entryMatch.Success) { throw "Malformed mapping entry on line $lineNumber." }
            $keyText = $entryMatch.Groups[1].Value
            $afterColon = $entryMatch.Groups[2].Value
            $commentPosition = Get-CommentStart $afterColon
            $valueArea = $afterColon.Substring(0, $commentPosition)
            $valueLeftTrim = $valueArea.TrimStart(' ')
            $valueRightTrim = $valueLeftTrim.TrimEnd(' ')
            $isEmpty = ($valueRightTrim.Length -eq 0)

            if ($null -eq $previousNode) {
                $parentNode = $rootNode
                if ($indent -ne 0) { throw "Unexpected indentation on line $lineNumber." }
            }
            elseif ($indent -gt $previousIndent) {
                if (-not $previousNode.isEmpty) { throw "Unexpected indentation on line $lineNumber." }
                $previousNode.childIndent = $indent
                [void]$levels.Add($previousNode)
                $parentNode = $previousNode
            }
            else {
                while ($levels.Count -gt 1 -and $indent -lt $levels[$levels.Count - 1].childIndent) { $levels.RemoveAt($levels.Count - 1) }
                $parentNode = $levels[$levels.Count - 1]
                if ($indent -ne $parentNode.childIndent) { throw "Inconsistent indentation on line $lineNumber." }
            }

            if ($parentNode.keyMap.ContainsKey($keyText)) { throw "Duplicate mapping key on line $lineNumber." }
            $keyPath = @($parentNode.path) + @($keyText)
            $node = [pscustomobject]@{ key = $keyText; parent = $parentNode; path = $keyPath; keyMap = [System.Collections.Hashtable]::new([StringComparer]::Ordinal); childIndent = -1; isEmpty = $isEmpty; lineStart = $lineStart; lineNumber = $lineNumber; valueChar = -1; valueText = $valueRightTrim }
            $parentNode.keyMap.Add($keyText, $node)
            [void]$nodes.Add($node)

            if (-not $isEmpty) {
                $firstValueCharacter = $valueLeftTrim[0]
                if (@('[', '{', '&', '*', '!', '|', '>') -contains [string]$firstValueCharacter) { throw "Only scalar values are supported (line $lineNumber)." }
                if ([regex]::IsMatch($valueRightTrim, '^-\s')) { throw "Sequences are not supported (line $lineNumber)." }
                $leadingSpaces = $valueArea.Length - $valueArea.TrimStart(' ').Length
                $node.valueChar = $charBase + $lineStart + $indent + $keyText.Length + 1 + $leadingSpaces
            }
            $previousNode = $node
            $previousIndent = $indent
        }
        $lineStart = $nextStart
    }

    $wantedPath = @('jobs', 'test', 'strategy', 'matrix', 'retry')
    $retryNode = $rootNode
    foreach ($wantedKey in $wantedPath) {
        if (-not $retryNode.keyMap.ContainsKey($wantedKey)) { throw 'Required jobs.test.strategy.matrix.retry setting is missing.' }
        $retryNode = $retryNode.keyMap[$wantedKey]
    }
    if ($retryNode.isEmpty -or $retryNode.valueText -cne '2') { throw 'retry must be the integer scalar 2.' }

    $afdataOutput = & afdata read $targetPath '/jobs/test/strategy/matrix/retry' '--require-type' 'integer' '--raw'
    $afdataExitCode = $LASTEXITCODE
    if ($afdataExitCode -ne 0) { throw "afdata rejected build.yaml (exit $afdataExitCode)." }
    $afdataValue = [string]::Join('', @($afdataOutput))
    if ($afdataValue -cne '2') { throw 'afdata did not read retry as the integer 2.' }

    $replacementByteOffset = $strictUtf8.GetByteCount($text.Substring(0, $retryNode.valueChar))
    if ($replacementByteOffset -lt 0 -or $replacementByteOffset -ge $originalBytes.Length -or $originalBytes[$replacementByteOffset] -ne [byte][char]'2') { throw 'Could not locate the exact retry scalar byte.' }
    $updatedBytes = New-Object byte[] ($originalBytes.Length)
    [Array]::Copy($originalBytes, 0, $updatedBytes, 0, $originalBytes.Length)
    $updatedBytes[$replacementByteOffset] = [byte][char]'3'
    [IO.File]::WriteAllBytes($targetPath, $updatedBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
