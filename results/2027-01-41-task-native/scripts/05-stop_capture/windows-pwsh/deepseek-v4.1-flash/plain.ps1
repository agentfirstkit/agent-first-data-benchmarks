$ErrorActionPreference = 'Stop'

function Read-YamlQuoted {
    param(
        [string]$LineText,
        [int]$StartPos,
        [int]$LineNumber
    )

    $n = $LineText.Length
    $quote = $LineText[$StartPos]
    $builder = New-Object System.Text.StringBuilder

    if ($quote -eq "'") {
        $j = $StartPos + 1
        while ($j -lt $n) {
            $ch = $LineText[$j]
            if ($ch -eq "'") {
                if (($j + 1) -lt $n -and $LineText[$j + 1] -eq "'") {
                    [void]$builder.Append("'")
                    $j += 2
                    continue
                }
                return @{
                    EndPos = ($j + 1)
                    Value = $builder.ToString()
                }
            }
            $code = [int][char]$ch
            if ($code -lt 0x20 -and $code -ne 0x09) {
                throw "Invalid control character on line $LineNumber"
            }
            [void]$builder.Append($ch)
            $j++
        }
        throw "Unterminated single-quoted scalar on line $LineNumber"
    }

    $j = $StartPos + 1
    while ($j -lt $n) {
        $ch = $LineText[$j]
        if ($ch -eq '"') {
            return @{
                EndPos = ($j + 1)
                Value = $builder.ToString()
            }
        }
        if ($ch -eq '\') {
            $j++
            if ($j -ge $n) {
                throw "Unterminated escape on line $LineNumber"
            }
            $esc = $LineText[$j]
            switch -CaseSensitive ($esc) {
                '0' { [void]$builder.Append([char]0); $j++ }
                'a' { [void]$builder.Append([char]7); $j++ }
                'b' { [void]$builder.Append([char]8); $j++ }
                't' { [void]$builder.Append([char]9); $j++ }
                'n' { [void]$builder.Append([char]10); $j++ }
                'v' { [void]$builder.Append([char]11); $j++ }
                'f' { [void]$builder.Append([char]12); $j++ }
                'r' { [void]$builder.Append([char]13); $j++ }
                'e' { [void]$builder.Append([char]27); $j++ }
                ' ' { [void]$builder.Append(' '); $j++ }
                '"' { [void]$builder.Append('"'); $j++ }
                '/' { [void]$builder.Append('/'); $j++ }
                '\' { [void]$builder.Append('\'); $j++ }
                'N' { [void]$builder.Append([char]0x85); $j++ }
                '_' { [void]$builder.Append([char]0xA0); $j++ }
                'L' { [void]$builder.Append([char]0x2028); $j++ }
                'P' { [void]$builder.Append([char]0x2029); $j++ }
                'x' {
                    if (($j + 2) -ge $n) { throw "Invalid hex escape on line $LineNumber" }
                    $hex = $LineText.Substring($j + 1, 2)
                    if ($hex -notmatch '^[0-9A-Fa-f]{2}$') { throw "Invalid hex escape on line $LineNumber" }
                    [void]$builder.Append([char][Convert]::ToInt32($hex, 16))
                    $j += 3
                }
                'u' {
                    if (($j + 4) -ge $n) { throw "Invalid unicode escape on line $LineNumber" }
                    $hex = $LineText.Substring($j + 1, 4)
                    if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { throw "Invalid unicode escape on line $LineNumber" }
                    [void]$builder.Append([char][Convert]::ToInt32($hex, 16))
                    $j += 5
                }
                'U' {
                    if (($j + 8) -ge $n) { throw "Invalid unicode escape on line $LineNumber" }
                    $hex = $LineText.Substring($j + 1, 8)
                    if ($hex -notmatch '^[0-9A-Fa-f]{8}$') { throw "Invalid unicode escape on line $LineNumber" }
                    $cp = [Convert]::ToInt32($hex, 16)
                    if ($cp -gt 0x10FFFF -or ($cp -ge 0xD800 -and $cp -le 0xDFFF)) {
                        throw "Invalid unicode code point on line $LineNumber"
                    }
                    [void]$builder.Append([char]::ConvertFromUtf32($cp))
                    $j += 9
                }
                default {
                    throw "Invalid escape sequence on line $LineNumber"
                }
            }
            continue
        }
        $code = [int][char]$ch
        if ($code -lt 0x20 -and $code -ne 0x09) {
            throw "Invalid control character on line $LineNumber"
        }
        [void]$builder.Append($ch)
        $j++
    }
    throw "Unterminated double-quoted scalar on line $LineNumber"
}

function Read-YamlLineEntry {
    param(
        [string]$LineText,
        [int]$AbsoluteStart,
        [int]$LineNumber
    )

    $s = $LineText
    $n = $s.Length

    $keyText = $null
    $colon = -1

    if ($s[0] -eq "'" -or $s[0] -eq '"') {
        $qkey = Read-YamlQuoted -LineText $s -StartPos 0 -LineNumber $LineNumber
        $keyText = $qkey.Value
        $p = $qkey.EndPos
        while ($p -lt $n -and ($s[$p] -eq ' ' -or $s[$p] -eq "`t")) { $p++ }
        if ($p -ge $n -or $s[$p] -ne ':') {
            throw "Missing mapping colon on line $LineNumber"
        }
        $colon = $p
    } else {
        $first = $s[0]
        $forbiddenStart = '[],{}&*!|>''"%@`'
        if ($forbiddenStart.IndexOf($first) -ge 0) {
            throw "Invalid key start on line $LineNumber"
        }
        if (($first -eq '-' -or $first -eq '?' -or $first -eq ':') -and ($n -eq 1 -or $s[1] -eq ' ' -or $s[1] -eq "`t")) {
            throw "Invalid key start on line $LineNumber"
        }
        $j = 0
        while ($j -lt $n) {
            $ch = $s[$j]
            if ($ch -eq '#') {
                if ($j -eq 0 -or $s[$j - 1] -eq ' ' -or $s[$j - 1] -eq "`t") {
                    break
                }
            }
            if ($ch -eq ':') {
                if (($j + 1) -eq $n -or $s[$j + 1] -eq ' ' -or $s[$j + 1] -eq "`t") {
                    $colon = $j
                    break
                }
            }
            $j++
        }
        if ($colon -lt 0) {
            throw "Missing mapping colon on line $LineNumber"
        }
        $keyEnd = $colon
        while ($keyEnd -gt 0 -and ($s[$keyEnd - 1] -eq ' ' -or $s[$keyEnd - 1] -eq "`t")) {
            $keyEnd--
        }
        if ($keyEnd -le 0) {
            throw "Empty mapping key on line $LineNumber"
        }
        $keyText = $s.Substring(0, $keyEnd)
    }

    if (($colon + 1) -lt $n -and $s[$colon + 1] -ne ' ' -and $s[$colon + 1] -ne "`t") {
        throw "Invalid mapping colon on line $LineNumber"
    }

    $valuePos = $colon + 1
    while ($valuePos -lt $n -and ($s[$valuePos] -eq ' ' -or $s[$valuePos] -eq "`t")) {
        $valuePos++
    }
    if ($valuePos -ge $n -or $s[$valuePos] -eq '#') {
        return @{
            KeyText = $keyText
            IsEmpty = $true
            ValueNode = $null
        }
    }

    $vch = $s[$valuePos]
    if ($vch -eq "'" -or $vch -eq '"') {
        $qval = Read-YamlQuoted -LineText $s -StartPos $valuePos -LineNumber $LineNumber
        $afterQuote = $qval.EndPos
        $p = $afterQuote
        while ($p -lt $n -and ($s[$p] -eq ' ' -or $s[$p] -eq "`t")) { $p++ }
        if ($p -lt $n) {
            if ($s[$p] -ne '#') {
                throw "Unexpected content after quoted scalar on line $LineNumber"
            }
            if ($p -eq $afterQuote) {
                throw "Comment must be separated by whitespace on line $LineNumber"
            }
        }
        return @{
            KeyText = $keyText
            IsEmpty = $false
            ValueNode = @{
                Kind = 'Scalar'
                ScalarType = 'String'
                Value = $qval.Value
                IsPlain = $false
                TokenStart = ($AbsoluteStart + $valuePos)
                TokenEnd = ($AbsoluteStart + $afterQuote)
            }
        }
    }

$forbiddenValueStart = '[],{}&*!|>''"%@`'
    if ($forbiddenValueStart.IndexOf($vch) -ge 0) {
        throw "Unsupported or invalid scalar on line $LineNumber"
    }
    if (($vch -eq '-' -or $vch -eq '?' -or $vch -eq ':') -and (($valuePos + 1) -ge $n -or $s[$valuePos + 1] -eq ' ' -or $s[$valuePos + 1] -eq "`t")) {
        throw "Invalid scalar start on line $LineNumber"
    }

    $j = $valuePos
    $commentPos = $n
    while ($j -lt $n) {
        $ch = $s[$j]
        if ($ch -eq '#') {
            if ($j -eq $valuePos) {
                $commentPos = $j
                break
            }
            if ($s[$j - 1] -eq ' ' -or $s[$j - 1] -eq "`t") {
                $commentPos = $j
                break
            }
        }
        $j++
    }

    $tokenEnd = $commentPos
    while ($tokenEnd -gt $valuePos -and ($s[$tokenEnd - 1] -eq ' ' -or $s[$tokenEnd - 1] -eq "`t")) {
        $tokenEnd--
    }
    if ($tokenEnd -le $valuePos) {
        throw "Invalid empty scalar on line $LineNumber"
    }

    $raw = $s.Substring($valuePos, $tokenEnd - $valuePos)
    $rawLen = $raw.Length
    for ($k = 0; $k -lt $rawLen; $k++) {
        if ($raw[$k] -eq ':') {
            if (($k + 1) -eq $rawLen -or $raw[$k + 1] -eq ' ' -or $raw[$k + 1] -eq "`t") {
                throw "Invalid mapping indicator inside scalar on line $LineNumber"
            }
        }
        $code = [int][char]$raw[$k]
        if ($code -lt 0x20 -and $code -ne 0x09) {
            throw "Invalid control character on line $LineNumber"
        }
    }

    $scalarType = 'Other'
    if ($raw -ceq 'true' -or $raw -ceq 'True' -or $raw -ceq 'TRUE') {
        $scalarType = 'BooleanTrue'
    } elseif ($raw -ceq 'false' -or $raw -ceq 'False' -or $raw -ceq 'FALSE') {
        $scalarType = 'BooleanFalse'
    }

    return @{
        KeyText = $keyText
        IsEmpty = $false
        ValueNode = @{
            Kind = 'Scalar'
            ScalarType = $scalarType
            Value = $raw
            IsPlain = $true
            TokenStart = ($AbsoluteStart + $valuePos)
            TokenEnd = ($AbsoluteStart + $tokenEnd)
        }
    }
}

function Read-YamlMapping {
    param(
        [object]$Lines,
        [ref]$LineIndex,
        [int]$Indent,
        [int]$LineCount
    )

    $entries = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)
    $mapNode = @{
        Kind = 'Map'
        Entries = $entries
    }

    while ($LineIndex.Value -lt $LineCount) {
        $lineObj = $Lines[$LineIndex.Value]
        $lineIndent = [int]$lineObj.Indent
        if ($lineIndent -lt $Indent) {
            break
        }
        if ($lineIndent -gt $Indent) {
            throw "Unexpected indentation on line $($lineObj.LineNumber)"
        }

        $entry = Read-YamlLineEntry -LineText $lineObj.Text -AbsoluteStart $lineObj.Start -LineNumber $lineObj.LineNumber
        if ($entries.ContainsKey($entry.KeyText)) {
            throw "Duplicate key '$($entry.KeyText)' on line $($lineObj.LineNumber)"
        }

        $LineIndex.Value = $LineIndex.Value + 1

        if ($entry.IsEmpty) {
            if ($LineIndex.Value -lt $LineCount -and [int]$Lines[$LineIndex.Value].Indent -gt $Indent) {
                $childIndent = [int]$Lines[$LineIndex.Value].Indent
                $childNode = Read-YamlMapping -Lines $Lines -LineIndex $LineIndex -Indent $childIndent -LineCount $LineCount
                $entries.Add($entry.KeyText, $childNode)
            } else {
                $entries.Add($entry.KeyText, @{
                    Kind = 'Scalar'
                    ScalarType = 'Null'
                    Value = $null
                    IsPlain = $false
                    TokenStart = -1
                    TokenEnd = -1
                })
            }
        } else {
            $entries.Add($entry.KeyText, $entry.ValueNode)
        }
    }

    return $mapNode
}

function Get-RecordingBytes {
    param([string]$RootPath)

    $filePath = [System.IO.Path]::Combine($RootPath, 'recording.yaml')

    try {
        $fileAttrs = [System.IO.File]::GetAttributes($filePath)
    } catch {
        throw "Missing recording.yaml"
    }
    if (($fileAttrs -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw "recording.yaml is not a regular file"
    }
    if (($fileAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "recording.yaml is a link"
    }

    $rawBytes = [System.IO.File]::ReadAllBytes($filePath)
    $bomLength = 0
    if ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF) {
        $bomLength = 3
    }

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    try {
        if ($rawBytes.Length -eq $bomLength) {
            $decodedText = ''
        } else {
            $decodedText = $strictUtf8.GetString($rawBytes, $bomLength, $rawBytes.Length - $bomLength)
        }
    } catch {
        throw "recording.yaml is not valid UTF-8"
    }

    for ($ci = 0; $ci -lt $decodedText.Length; $ci++) {
        $code = [int][char]$decodedText[$ci]
        if ($code -lt 0x20 -and $code -ne 0x09 -and $code -ne 0x0A -and $code -ne 0x0D) {
            throw "Invalid control character in recording.yaml"
        }
        if ($code -eq 0x7F) {
            throw "Invalid control character in recording.yaml"
        }
    }

    $lineObjects = New-Object 'System.Collections.Generic.List[object]'
    $textLength = $decodedText.Length
    $pos = 0
    $lineNumber = 0
    while ($pos -lt $textLength) {
        $lineNumber++
        $lineStart = $pos
        while ($pos -lt $textLength -and $decodedText[$pos] -ne "`n" -and $decodedText[$pos] -ne "`r") {
            $pos++
        }
        $lineEnd = $pos
        if ($pos -lt $textLength) {
            if ($decodedText[$pos] -eq "`r") {
                $pos++
                if ($pos -lt $textLength -and $decodedText[$pos] -eq "`n") {
                    $pos++
                }
            } else {
                $pos++
            }
        }

        $indent = 0
        $scan = $lineStart
        while ($scan -lt $lineEnd -and $decodedText[$scan] -eq ' ') {
            $indent++
            $scan++
        }
        if ($scan -lt $lineEnd -and $decodedText[$scan] -eq "`t") {
            $tail = $scan
            while ($tail -lt $lineEnd -and ($decodedText[$tail] -eq ' ' -or $decodedText[$tail] -eq "`t")) {
                $tail++
            }
            if ($tail -ge $lineEnd -or $decodedText[$tail] -eq '#') {
                continue
            }
            throw "Tab used for indentation on line $lineNumber"
        }
        if ($scan -ge $lineEnd -or $decodedText[$scan] -eq '#') {
            continue
        }

        $lineText = $decodedText.Substring($scan, $lineEnd - $scan)
        [void]$lineObjects.Add(@{
            Indent = $indent
            Start = $scan
            Text = $lineText
            LineNumber = $lineNumber
        })
    }

    if ($lineObjects.Count -eq 0) {
        throw "Missing audio.capture field"
    }

    $lineIndexValue = 0
    $rootIndent = [int]$lineObjects[0].Indent
    $rootNode = Read-YamlMapping -Lines $lineObjects -LineIndex ([ref]$lineIndexValue) -Indent $rootIndent -LineCount $lineObjects.Count
    if ($lineIndexValue -ne $lineObjects.Count) {
        throw "Malformed YAML document"
    }

    $audioNode = $null
    if (-not $rootNode.Entries.TryGetValue('audio', [ref]$audioNode)) {
        throw "Missing audio field"
    }
    if ($audioNode.Kind -ne 'Map') {
        throw "audio is not a mapping"
    }
    $captureNode = $null
    if (-not $audioNode.Entries.TryGetValue('capture', [ref]$captureNode)) {
        throw "Missing audio.capture field"
    }
    if ($captureNode.Kind -ne 'Scalar') {
        throw "audio.capture is not a boolean"
    }
    if ($captureNode.ScalarType -eq 'BooleanFalse') {
        throw "audio.capture is already false"
    }
    if ($captureNode.ScalarType -ne 'BooleanTrue') {
        throw "audio.capture is not a boolean true"
    }

    $tokenStart = [int]$captureNode.TokenStart
    $tokenEnd = [int]$captureNode.TokenEnd
    if ($tokenStart -lt 0 -or $tokenEnd -le $tokenStart -or $tokenEnd -gt $decodedText.Length) {
        throw "Invalid audio.capture value location"
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false, $false)
    $prefixCharCount = $tokenStart
    $prefixByteCount = $utf8NoBom.GetByteCount($decodedText.Substring(0, $prefixCharCount))
    $tokenByteStart = $bomLength + $prefixByteCount
    $originalTokenText = $decodedText.Substring($tokenStart, $tokenEnd - $tokenStart)
    $originalTokenBytes = $utf8NoBom.GetBytes($originalTokenText)
    $tokenByteEnd = $tokenByteStart + $originalTokenBytes.Length

    if ($tokenByteStart -lt $bomLength -or $tokenByteEnd -gt $rawBytes.Length) {
        throw "Invalid value byte location"
    }
    for ($bi = 0; $bi -lt $originalTokenBytes.Length; $bi++) {
        if ($rawBytes[$tokenByteStart + $bi] -ne $originalTokenBytes[$bi]) {
            throw "Value byte verification failed"
        }
    }

    $falseBytes = [System.Text.Encoding]::ASCII.GetBytes('false')
    $newLength = $bomLength + ($tokenByteStart - $bomLength) + $falseBytes.Length + ($rawBytes.Length - $tokenByteEnd)
    $newBytes = New-Object byte[] $newLength

    $dest = 0
    if ($bomLength -gt 0) {
        [System.Array]::Copy($rawBytes, 0, $newBytes, 0, $bomLength)
        $dest = $bomLength
    }
    $prefixRawLength = $tokenByteStart - $bomLength
    if ($prefixRawLength -gt 0) {
        [System.Array]::Copy($rawBytes, $bomLength, $newBytes, $dest, $prefixRawLength)
        $dest += $prefixRawLength
    }
    [System.Array]::Copy($falseBytes, 0, $newBytes, $dest, $falseBytes.Length)
    $dest += $falseBytes.Length
    $suffixRawLength = $rawBytes.Length - $tokenByteEnd
    if ($suffixRawLength -gt 0) {
        [System.Array]::Copy($rawBytes, $tokenByteEnd, $newBytes, $dest, $suffixRawLength)
    }

    return @{
        FilePath = $filePath
        Bytes = $newBytes
    }
}

try {
    if ($args.Count -ne 1) {
        throw "Expected exactly one argument: ROOT"
    }
    $rootArg = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArg)) {
        throw "ROOT must not be empty"
    }
    if ($rootArg.IndexOf([char]0) -ge 0) {
        throw "Invalid ROOT path"
    }

    $pwdPath = (Get-Location).ProviderPath
    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $combinedPath = $rootArg
    } else {
        $combinedPath = [System.IO.Path]::Combine($pwdPath, $rootArg)
    }
    $rootFullPath = [System.IO.Path]::GetFullPath($combinedPath)

    try {
        $rootAttrs = [System.IO.File]::GetAttributes($rootFullPath)
    } catch {
        throw "ROOT does not exist"
    }
    if (($rootAttrs -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw "ROOT is not a directory"
    }
    if (($rootAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "ROOT is a link"
    }

    $result = Get-RecordingBytes -RootPath $rootFullPath
    [System.IO.File]::WriteAllBytes($result.FilePath, $result.Bytes)
    exit 0
} catch {
    [Console]::Error.WriteLine("error: " + $_.Exception.Message)
    exit 1
}
