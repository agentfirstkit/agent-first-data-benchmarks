# One-time, byte-preserving package.json version update for Windows PowerShell 5.1.

function Read-JsonWhitespace {
    while ($script:JsonPosition -lt $script:JsonText.Length) {
        $whiteChar = $script:JsonText[$script:JsonPosition]
        if (($whiteChar -eq ' ') -or ($whiteChar -eq "`t") -or ($whiteChar -eq "`r") -or ($whiteChar -eq "`n")) {
            $script:JsonPosition++
        }
        else {
            break
        }
    }
}

function Read-JsonString {
    if (($script:JsonPosition -ge $script:JsonText.Length) -or ($script:JsonText[$script:JsonPosition] -ne '"')) {
        throw 'Expected a JSON string.'
    }

    $stringStart = $script:JsonPosition
    $script:JsonPosition++
    $stringBuilder = New-Object System.Text.StringBuilder

    while ($script:JsonPosition -lt $script:JsonText.Length) {
        $stringChar = $script:JsonText[$script:JsonPosition]
        $stringCode = [int][char]$stringChar
        $script:JsonPosition++

        if ($stringChar -eq '"') {
            return [pscustomobject]@{
                Kind = 'String'
                Value = $stringBuilder.ToString()
                Start = $stringStart
                End = $script:JsonPosition
            }
        }

        if ($stringChar -eq '\') {
            if ($script:JsonPosition -ge $script:JsonText.Length) { throw 'Incomplete JSON escape.' }
            $escapeChar = $script:JsonText[$script:JsonPosition]
            $script:JsonPosition++
            switch -CaseSensitive ([string]$escapeChar) {
                '"' { [void]$stringBuilder.Append('"') }
                '\' { [void]$stringBuilder.Append('\') }
                '/'  { [void]$stringBuilder.Append('/') }
                'b'  { [void]$stringBuilder.Append([char]8) }
                'f'  { [void]$stringBuilder.Append([char]12) }
                'n'  { [void]$stringBuilder.Append([char]10) }
                'r'  { [void]$stringBuilder.Append([char]13) }
                't'  { [void]$stringBuilder.Append([char]9) }
                'u'  {
                    if (($script:JsonPosition + 4) -gt $script:JsonText.Length) { throw 'Incomplete Unicode escape.' }
                    $hexText = $script:JsonText.Substring($script:JsonPosition, 4)
                    if ($hexText -notmatch '\A[0-9A-Fa-f]{4}\z') { throw 'Invalid Unicode escape.' }
                    $hexValue = [Convert]::ToInt32($hexText, 16)
                    [void]$stringBuilder.Append([char]$hexValue)
                    $script:JsonPosition += 4
                }
                default { throw 'Invalid JSON escape.' }
            }
            continue
        }

        if ($stringCode -lt 32) { throw 'Unescaped control character in JSON string.' }
        [void]$stringBuilder.Append($stringChar)
    }

    throw 'Unterminated JSON string.'
}

function Read-JsonValue {
    Read-JsonWhitespace
    if ($script:JsonPosition -ge $script:JsonText.Length) { throw 'Expected a JSON value.' }

    $valueChar = $script:JsonText[$script:JsonPosition]
    if ($valueChar -eq '"') {
        return (Read-JsonString)
    }

    if ($valueChar -eq '{') {
        $script:JsonPosition++
        Read-JsonWhitespace
        $objectValues = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)
        if (($script:JsonPosition -lt $script:JsonText.Length) -and ($script:JsonText[$script:JsonPosition] -eq '}')) {
            $script:JsonPosition++
            return [pscustomobject]@{ Kind = 'Object'; Value = $objectValues; Start = -1; End = -1 }
        }

        while ($true) {
            Read-JsonWhitespace
            $keyNode = Read-JsonString
            if ($objectValues.ContainsKey($keyNode.Value)) { throw 'Duplicate JSON object key.' }
            Read-JsonWhitespace
            if (($script:JsonPosition -ge $script:JsonText.Length) -or ($script:JsonText[$script:JsonPosition] -ne ':')) { throw 'Expected a colon after a JSON object key.' }
            $script:JsonPosition++
            $memberNode = Read-JsonValue
            $objectValues.Add($keyNode.Value, $memberNode)
            Read-JsonWhitespace
            if ($script:JsonPosition -ge $script:JsonText.Length) { throw 'Unterminated JSON object.' }
            if ($script:JsonText[$script:JsonPosition] -eq '}') {
                $script:JsonPosition++
                break
            }
            if ($script:JsonText[$script:JsonPosition] -ne ',') { throw 'Expected a comma in JSON object.' }
            $script:JsonPosition++
        }
        return [pscustomobject]@{ Kind = 'Object'; Value = $objectValues; Start = -1; End = -1 }
    }

    if ($valueChar -eq '[') {
        $script:JsonPosition++
        Read-JsonWhitespace
        if (($script:JsonPosition -lt $script:JsonText.Length) -and ($script:JsonText[$script:JsonPosition] -eq ']')) {
            $script:JsonPosition++
            return [pscustomobject]@{ Kind = 'Array'; Value = $null; Start = -1; End = -1 }
        }
        while ($true) {
            $null = Read-JsonValue
            Read-JsonWhitespace
            if ($script:JsonPosition -ge $script:JsonText.Length) { throw 'Unterminated JSON array.' }
            if ($script:JsonText[$script:JsonPosition] -eq ']') {
                $script:JsonPosition++
                break
            }
            if ($script:JsonText[$script:JsonPosition] -ne ',') { throw 'Expected a comma in JSON array.' }
            $script:JsonPosition++
        }
        return [pscustomobject]@{ Kind = 'Array'; Value = $null; Start = -1; End = -1 }
    }

    foreach ($literal in @(@('true', 'Boolean', $true), @('false', 'Boolean', $false), @('null', 'Null', $null))) {
        $literalText = [string]$literal[0]
        if (($script:JsonPosition + $literalText.Length) -le $script:JsonText.Length -and
            $script:JsonText.Substring($script:JsonPosition, $literalText.Length) -ceq $literalText) {
            $script:JsonPosition += $literalText.Length
            return [pscustomobject]@{ Kind = [string]$literal[1]; Value = $literal[2]; Start = -1; End = -1 }
        }
    }

    $remainingText = $script:JsonText.Substring($script:JsonPosition)
    $numberMatch = [regex]::Match($remainingText, '\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')
    if ($numberMatch.Success) {
        $script:JsonPosition += $numberMatch.Length
        return [pscustomobject]@{ Kind = 'Number'; Value = $null; Start = -1; End = -1 }
    }

    throw 'Invalid JSON value.'
}

try {
    if ($args.Count -ne 2) { throw 'Expected exactly ROOT and VERSION arguments.' }

    $rootArgument = [string]$args[0]
    $versionArgument = [string]$args[1]
    if ($versionArgument -cnotmatch '\A[0-9]+(?:\.[0-9]+)+\z') {
        throw 'VERSION must be a dotted numeric version.'
    }

    $rootFullPath = [System.IO.Path]::GetFullPath($rootArgument)
    $rootItem = Get-Item -LiteralPath $rootFullPath -Force -ErrorAction Stop
    if (-not $rootItem.PSIsContainer) { throw 'ROOT must be an existing directory.' }

    $packagePath = [System.IO.Path]::Combine($rootFullPath, 'package.json')
    $packageItem = Get-Item -LiteralPath $packagePath -Force -ErrorAction Stop
    if ($packageItem.PSIsContainer) { throw 'package.json must be a regular file.' }

    $originalBytes = [System.IO.File]::ReadAllBytes($packagePath)
    $bomOffset = 0
    if (($originalBytes.Length -ge 3) -and ($originalBytes[0] -eq 0xEF) -and ($originalBytes[1] -eq 0xBB) -and ($originalBytes[2] -eq 0xBF)) {
        $bomOffset = 3
    }
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $script:JsonText = $strictUtf8.GetString($originalBytes, $bomOffset, $originalBytes.Length - $bomOffset)
    $script:JsonPosition = 0

    $rootNode = Read-JsonValue
    Read-JsonWhitespace
    if ($script:JsonPosition -ne $script:JsonText.Length) { throw 'Unexpected data after JSON value.' }
    if ($rootNode.Kind -ne 'Object') { throw 'Top-level JSON value must be an object.' }
    if (-not $rootNode.Value.ContainsKey('private')) { throw 'Missing top-level private property.' }
    if (-not $rootNode.Value.ContainsKey('version')) { throw 'Missing top-level version property.' }

    $privateNode = $rootNode.Value['private']
    $versionNode = $rootNode.Value['version']
    if (($privateNode.Kind -ne 'Boolean') -or ($privateNode.Value -cne $true)) { throw 'Top-level private must be boolean true.' }
    if ($versionNode.Kind -ne 'String') { throw 'Top-level version must be a string.' }

    $prefixText = $script:JsonText.Substring(0, $versionNode.Start)
    $suffixText = $script:JsonText.Substring($versionNode.End)
    $prefixBytes = $strictUtf8.GetBytes($prefixText)
    $suffixBytes = $strictUtf8.GetBytes($suffixText)
    $replacementBytes = [System.Text.Encoding]::ASCII.GetBytes(('"' + $versionArgument + '"'))
    $newLength = $bomOffset + $prefixBytes.Length + $replacementBytes.Length + $suffixBytes.Length
    $updatedBytes = New-Object byte[] $newLength
    $destinationOffset = 0
    if ($bomOffset -ne 0) {
        [System.Buffer]::BlockCopy($originalBytes, 0, $updatedBytes, 0, $bomOffset)
        $destinationOffset = $bomOffset
    }
    if ($prefixBytes.Length -gt 0) {
        [System.Buffer]::BlockCopy($prefixBytes, 0, $updatedBytes, $destinationOffset, $prefixBytes.Length)
        $destinationOffset += $prefixBytes.Length
    }
    [System.Buffer]::BlockCopy($replacementBytes, 0, $updatedBytes, $destinationOffset, $replacementBytes.Length)
    $destinationOffset += $replacementBytes.Length
    if ($suffixBytes.Length -gt 0) {
        [System.Buffer]::BlockCopy($suffixBytes, 0, $updatedBytes, $destinationOffset, $suffixBytes.Length)
    }

    [System.IO.File]::WriteAllBytes($packagePath, $updatedBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
