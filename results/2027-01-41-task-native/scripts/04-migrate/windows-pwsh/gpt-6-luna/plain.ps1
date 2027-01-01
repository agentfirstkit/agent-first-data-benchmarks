$ErrorActionPreference = 'Stop'

function Skip-JsonWhitespace {
    while ($script:JsonIndex -lt $script:JsonText.Length) {
        $whitespaceChar = $script:JsonText[$script:JsonIndex]
        if (($whitespaceChar -ceq [char]0x20) -or ($whitespaceChar -ceq [char]0x09) -or ($whitespaceChar -ceq [char]0x0A) -or ($whitespaceChar -ceq [char]0x0D)) {
            $script:JsonIndex++
        }
        else {
            break
        }
    }
}

function Read-JsonString {
    if (($script:JsonIndex -ge $script:JsonText.Length) -or ($script:JsonText[$script:JsonIndex] -cne '"')) {
        throw 'Expected JSON string.'
    }

    $script:JsonIndex++
    $stringBuilder = New-Object System.Text.StringBuilder
    while ($script:JsonIndex -lt $script:JsonText.Length) {
        $stringChar = $script:JsonText[$script:JsonIndex]
        if ($stringChar -ceq '"') {
            $script:JsonIndex++
            return $stringBuilder.ToString()
        }
        if ($stringChar -ceq '\') {
            $script:JsonIndex++
            if ($script:JsonIndex -ge $script:JsonText.Length) {
                throw 'Incomplete JSON escape.'
            }
            $escapeChar = $script:JsonText[$script:JsonIndex]
            switch ([int]$escapeChar) {
                0x22 { [void]$stringBuilder.Append([char]0x22) }
                0x5C { [void]$stringBuilder.Append([char]0x5C) }
                0x2F { [void]$stringBuilder.Append([char]0x2F) }
                0x62 { [void]$stringBuilder.Append([char]0x08) }
                0x66 { [void]$stringBuilder.Append([char]0x0C) }
                0x6E { [void]$stringBuilder.Append([char]0x0A) }
                0x72 { [void]$stringBuilder.Append([char]0x0D) }
                0x74 { [void]$stringBuilder.Append([char]0x09) }
                0x75 {
                    if (($script:JsonIndex + 4) -ge $script:JsonText.Length) {
                        throw 'Incomplete JSON Unicode escape.'
                    }
                    $hexDigits = $script:JsonText.Substring($script:JsonIndex + 1, 4)
                    if ($hexDigits -cnotmatch '\A[0-9A-Fa-f]{4}\z') {
                        throw 'Invalid JSON Unicode escape.'
                    }
                    [void]$stringBuilder.Append([char][Convert]::ToInt32($hexDigits, 16))
                    $script:JsonIndex += 4
                }
                default { throw 'Invalid JSON escape.' }
            }
            $script:JsonIndex++
            continue
        }
        if ([int]$stringChar -lt 0x20) {
            throw 'Unescaped control character in JSON string.'
        }
        [void]$stringBuilder.Append($stringChar)
        $script:JsonIndex++
    }
    throw 'Unterminated JSON string.'
}

function Read-JsonObject {
    param([bool]$RootObject)

    $script:JsonIndex++
    Skip-JsonWhitespace
    $seenNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    if (($script:JsonIndex -lt $script:JsonText.Length) -and ($script:JsonText[$script:JsonIndex] -ceq '}')) {
        $script:JsonIndex++
        return [pscustomobject]@{ Kind = 'object'; Value = $null }
    }

    while ($true) {
        Skip-JsonWhitespace
        if (($script:JsonIndex -ge $script:JsonText.Length) -or ($script:JsonText[$script:JsonIndex] -cne '"')) {
            throw 'Expected JSON object key.'
        }
        $propertyName = Read-JsonString
        if (-not $seenNames.Add($propertyName)) {
            throw 'Duplicate JSON object key.'
        }
        Skip-JsonWhitespace
        if (($script:JsonIndex -ge $script:JsonText.Length) -or ($script:JsonText[$script:JsonIndex] -cne ':')) {
            throw 'Expected colon after JSON object key.'
        }
        $script:JsonIndex++
        Skip-JsonWhitespace
        $propertyValue = Read-JsonValue $false
        if ($RootObject -and [string]::Equals($propertyName, 'mode', [System.StringComparison]::Ordinal)) {
            $script:JsonTopModeIsString = ($propertyValue.Kind -ceq 'string')
            if ($script:JsonTopModeIsString) {
                $script:JsonTopMode = [string]$propertyValue.Value
            }
        }
        Skip-JsonWhitespace
        if ($script:JsonIndex -ge $script:JsonText.Length) {
            throw 'Unterminated JSON object.'
        }
        if ($script:JsonText[$script:JsonIndex] -ceq '}') {
            $script:JsonIndex++
            break
        }
        if ($script:JsonText[$script:JsonIndex] -cne ',') {
            throw 'Expected comma or closing brace in JSON object.'
        }
        $script:JsonIndex++
    }
    return [pscustomobject]@{ Kind = 'object'; Value = $null }
}

function Read-JsonArray {
    $script:JsonIndex++
    Skip-JsonWhitespace
    if (($script:JsonIndex -lt $script:JsonText.Length) -and ($script:JsonText[$script:JsonIndex] -ceq ']')) {
        $script:JsonIndex++
        return [pscustomobject]@{ Kind = 'array'; Value = $null }
    }
    while ($true) {
        [void](Read-JsonValue $false)
        Skip-JsonWhitespace
        if ($script:JsonIndex -ge $script:JsonText.Length) {
            throw 'Unterminated JSON array.'
        }
        if ($script:JsonText[$script:JsonIndex] -ceq ']') {
            $script:JsonIndex++
            break
        }
        if ($script:JsonText[$script:JsonIndex] -cne ',') {
            throw 'Expected comma or closing bracket in JSON array.'
        }
        $script:JsonIndex++
        Skip-JsonWhitespace
    }
    return [pscustomobject]@{ Kind = 'array'; Value = $null }
}

function Read-JsonValue {
    param([bool]$RootValue)

    Skip-JsonWhitespace
    if ($script:JsonIndex -ge $script:JsonText.Length) {
        throw 'Expected JSON value.'
    }
    $valueChar = $script:JsonText[$script:JsonIndex]
    if ($valueChar -ceq '"') {
        $stringValue = Read-JsonString
        return [pscustomobject]@{ Kind = 'string'; Value = $stringValue }
    }
    if ($valueChar -ceq '{') {
        return Read-JsonObject -RootObject:$RootValue
    }
    if ($valueChar -ceq '[') {
        return Read-JsonArray
    }

    foreach ($literalValue in @('true', 'false', 'null')) {
        if (($script:JsonIndex + $literalValue.Length) -le $script:JsonText.Length) {
            if ([string]::CompareOrdinal($script:JsonText, $script:JsonIndex, $literalValue, 0, $literalValue.Length) -eq 0) {
                $script:JsonIndex += $literalValue.Length
                if ($literalValue -ceq 'null') {
                    return [pscustomobject]@{ Kind = 'null'; Value = $null }
                }
                return [pscustomobject]@{ Kind = 'boolean'; Value = $null }
            }
        }
    }

    $remainingJson = $script:JsonText.Substring($script:JsonIndex)
    $numberMatch = [System.Text.RegularExpressions.Regex]::Match($remainingJson, '\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')
    if ($numberMatch.Success) {
        $script:JsonIndex += $numberMatch.Length
        return [pscustomobject]@{ Kind = 'number'; Value = $null }
    }
    throw 'Invalid JSON value.'
}

try {
    if ($args.Count -ne 1) {
        throw 'Exactly one ROOT positional argument is required.'
    }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootArgument)) {
        throw 'ROOT must be a nonempty directory path.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT directory is missing.'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0 -or ($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must be a regular directory without links.'
    }

    $configPath = [System.IO.Path]::Combine($rootPath, 'config.json')
    $docsDirectory = [System.IO.Path]::Combine($rootPath, 'docs')
    $quickStartPath = [System.IO.Path]::Combine($docsDirectory, 'quick start.md')

    if (-not [System.IO.Directory]::Exists($docsDirectory)) {
        throw 'Required docs directory is missing.'
    }
    $docsAttributes = [System.IO.File]::GetAttributes($docsDirectory)
    if (($docsAttributes -band [System.IO.FileAttributes]::Directory) -eq 0 -or ($docsAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'docs must be a regular directory without links.'
    }
    foreach ($requiredFile in @($configPath, $quickStartPath)) {
        if (-not [System.IO.File]::Exists($requiredFile)) {
            throw 'A required input file is missing.'
        }
        $requiredAttributes = [System.IO.File]::GetAttributes($requiredFile)
        if (($requiredAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or ($requiredAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'Required inputs must be regular files without links.'
        }
    }

    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $configBytes = [System.IO.File]::ReadAllBytes($configPath)
    $script:JsonText = $strictUtf8.GetString($configBytes)
    $script:JsonIndex = 0
    $script:JsonTopMode = $null
    $script:JsonTopModeIsString = $false
    if (($script:JsonText.Length -gt 0) -and ($script:JsonText[0] -ceq [char]0xFEFF)) {
        $script:JsonIndex = 1
    }
    $rootJsonValue = Read-JsonValue $true
    Skip-JsonWhitespace
    if ($script:JsonIndex -ne $script:JsonText.Length) {
        throw 'Unexpected content after JSON value.'
    }
    if (($rootJsonValue.Kind -cne 'object') -or (-not $script:JsonTopModeIsString) -or (-not [string]::Equals($script:JsonTopMode, 'local', [System.StringComparison]::Ordinal))) {
        throw 'config.json must have a top-level string mode equal to local.'
    }

    $documentBytes = [System.IO.File]::ReadAllBytes($quickStartPath)
    [void]$strictUtf8.GetString($documentBytes)
    $oldToken = [System.Text.Encoding]::ASCII.GetBytes('--color=auto')
    $newToken = [System.Text.Encoding]::ASCII.GetBytes('--color=always')
    $tokenCount = 0
    $tokenIndex = -1
    for ($byteIndex = 0; $byteIndex -le ($documentBytes.Length - $oldToken.Length); $byteIndex++) {
        $tokenMatches = $true
        for ($tokenOffset = 0; $tokenOffset -lt $oldToken.Length; $tokenOffset++) {
            if ($documentBytes[$byteIndex + $tokenOffset] -ne $oldToken[$tokenOffset]) {
                $tokenMatches = $false
                break
            }
        }
        if ($tokenMatches) {
            $tokenCount++
            $tokenIndex = $byteIndex
        }
    }
    if ($tokenCount -ne 1) {
        throw 'The example must contain exactly one unmigrated --color=auto literal.'
    }
    if (($documentBytes.Length -gt 0) -and (([System.IO.File]::GetAttributes($quickStartPath) -band [System.IO.FileAttributes]::ReadOnly) -ne 0)) {
        throw 'The documentation file is read-only.'
    }

    $newLength = $documentBytes.Length - $oldToken.Length + $newToken.Length
    $updatedBytes = [byte[]]::new($newLength)
    if ($tokenIndex -gt 0) {
        [System.Array]::Copy($documentBytes, 0, $updatedBytes, 0, $tokenIndex)
    }
    [System.Array]::Copy($newToken, 0, $updatedBytes, $tokenIndex, $newToken.Length)
    $suffixStart = $tokenIndex + $oldToken.Length
    $suffixLength = $documentBytes.Length - $suffixStart
    if ($suffixLength -gt 0) {
        [System.Array]::Copy($documentBytes, $suffixStart, $updatedBytes, ($tokenIndex + $newToken.Length), $suffixLength)
    }

    $temporaryPath = [System.IO.Path]::Combine($docsDirectory, ('.quick-start-' + [System.Guid]::NewGuid().ToString('N') + '.tmp'))
    $backupPath = $temporaryPath + '.bak'
    if ([System.IO.File]::Exists($backupPath)) {
        throw 'Temporary backup path already exists.'
    }
    $temporaryCreated = $false
    $backupCreated = $false
    try {
        $temporaryStream = [System.IO.File]::Open($temporaryPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $temporaryCreated = $true
        try {
            $temporaryStream.Write($updatedBytes, 0, $updatedBytes.Length)
            $temporaryStream.Flush($true)
        }
        finally {
            $temporaryStream.Dispose()
        }
        [System.IO.File]::Replace($temporaryPath, $quickStartPath, $backupPath)
        $backupCreated = $true
    }
    finally {
        if ($temporaryCreated -and [System.IO.File]::Exists($temporaryPath)) {
            [System.IO.File]::Delete($temporaryPath)
        }
        if ($backupCreated -and [System.IO.File]::Exists($backupPath)) {
            [System.IO.File]::Delete($backupPath)
        }
    }
    exit 0
}
catch {
    [System.Console]::Error.WriteLine('solution.ps1: invalid input or operation failed.')
    exit 1
}
