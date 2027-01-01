$ErrorActionPreference = 'Stop'

function Skip-JsonWhitespace {
    while ($script:JsonIndex -lt $script:JsonText.Length) {
        $whiteCode = [int][char]$script:JsonText[$script:JsonIndex]
        if ($whiteCode -eq 32 -or $whiteCode -eq 9 -or $whiteCode -eq 10 -or $whiteCode -eq 13) {
            $script:JsonIndex++
        }
        else {
            break
        }
    }
}

function Read-JsonString {
    if ($script:JsonIndex -ge $script:JsonText.Length -or [char]$script:JsonText[$script:JsonIndex] -ne '"') {
        throw 'Malformed JSON string.'
    }

    $stringStart = $script:JsonIndex
    $script:JsonIndex++
    $builder = New-Object System.Text.StringBuilder
    while ($script:JsonIndex -lt $script:JsonText.Length) {
        $currentChar = [char]$script:JsonText[$script:JsonIndex]
        $currentCode = [int]$currentChar
        if ($currentChar -eq '"') {
            $script:JsonIndex++
            return [pscustomobject]@{
                Kind = 'String'
                Value = $builder.ToString()
                Start = $stringStart
                End = $script:JsonIndex
            }
        }
        if ($currentCode -lt 32) {
            throw 'Malformed JSON string.'
        }
        if ($currentChar -eq '\') {
            $script:JsonIndex++
            if ($script:JsonIndex -ge $script:JsonText.Length) {
                throw 'Malformed JSON escape.'
            }
            $escapeChar = [char]$script:JsonText[$script:JsonIndex]
            $script:JsonIndex++
            switch -CaseSensitive ($escapeChar) {
                '"' { [void]$builder.Append('"') }
                '\' { [void]$builder.Append('\') }
                '/' { [void]$builder.Append('/') }
                'b' { [void]$builder.Append([char]8) }
                'f' { [void]$builder.Append([char]12) }
                'n' { [void]$builder.Append([char]10) }
                'r' { [void]$builder.Append([char]13) }
                't' { [void]$builder.Append([char]9) }
                'u' {
                    if ($script:JsonIndex + 4 -gt $script:JsonText.Length) {
                        throw 'Malformed JSON Unicode escape.'
                    }
                    $hexDigits = $script:JsonText.Substring($script:JsonIndex, 4)
                    if ($hexDigits -cnotmatch '\A[0-9A-Fa-f]{4}\z') {
                        throw 'Malformed JSON Unicode escape.'
                    }
                    [void]$builder.Append([char][Convert]::ToInt32($hexDigits, 16))
                    $script:JsonIndex += 4
                }
                default { throw 'Malformed JSON escape.' }
            }
        }
        else {
            [void]$builder.Append($currentChar)
            $script:JsonIndex++
        }
    }
    throw 'Unterminated JSON string.'
}

function Read-JsonObject {
    param([bool]$IsRoot)

    $script:JsonIndex++
    Skip-JsonWhitespace
    if ($script:JsonIndex -lt $script:JsonText.Length -and [char]$script:JsonText[$script:JsonIndex] -eq '}') {
        $script:JsonIndex++
        return [pscustomobject]@{ Kind = 'Object' }
    }

    while ($true) {
        Skip-JsonWhitespace
        $propertyName = Read-JsonString
        Skip-JsonWhitespace
        if ($script:JsonIndex -ge $script:JsonText.Length -or [char]$script:JsonText[$script:JsonIndex] -ne ':') {
            throw 'Malformed JSON object.'
        }
        $script:JsonIndex++
        $propertyValue = Read-JsonValue
        if ($IsRoot -and [string]::Equals([string]$propertyName.Value, 'version', [System.StringComparison]::Ordinal)) {
            $script:VersionPropertyFound = $true
            if ($propertyValue.Kind -eq 'String') {
                $script:VersionValueStart = $propertyValue.Start
                $script:VersionValueEnd = $propertyValue.End
            }
            else {
                $script:VersionIsString = $false
            }
        }
        Skip-JsonWhitespace
        if ($script:JsonIndex -ge $script:JsonText.Length) {
            throw 'Malformed JSON object.'
        }
        $separator = [char]$script:JsonText[$script:JsonIndex]
        if ($separator -eq '}') {
            $script:JsonIndex++
            break
        }
        if ($separator -ne ',') {
            throw 'Malformed JSON object.'
        }
        $script:JsonIndex++
    }
    return [pscustomobject]@{ Kind = 'Object' }
}

function Read-JsonArray {
    $script:JsonIndex++
    Skip-JsonWhitespace
    if ($script:JsonIndex -lt $script:JsonText.Length -and [char]$script:JsonText[$script:JsonIndex] -eq ']') {
        $script:JsonIndex++
        return [pscustomobject]@{ Kind = 'Array' }
    }
    while ($true) {
        [void](Read-JsonValue)
        Skip-JsonWhitespace
        if ($script:JsonIndex -ge $script:JsonText.Length) {
            throw 'Malformed JSON array.'
        }
        $separator = [char]$script:JsonText[$script:JsonIndex]
        if ($separator -eq ']') {
            $script:JsonIndex++
            break
        }
        if ($separator -ne ',') {
            throw 'Malformed JSON array.'
        }
        $script:JsonIndex++
    }
    return [pscustomobject]@{ Kind = 'Array' }
}

function Read-JsonValue {
    Skip-JsonWhitespace
    if ($script:JsonIndex -ge $script:JsonText.Length) {
        throw 'Missing JSON value.'
    }
    $valueStart = $script:JsonIndex
    $valueChar = [char]$script:JsonText[$script:JsonIndex]
    if ($valueChar -eq '"') {
        return Read-JsonString
    }
    if ($valueChar -eq '{') {
        return Read-JsonObject -IsRoot:$false
    }
    if ($valueChar -eq '[') {
        return Read-JsonArray
    }
    foreach ($literal in @('true', 'false', 'null')) {
        if ($script:JsonText.Length - $script:JsonIndex -ge $literal.Length -and
            [string]::CompareOrdinal($script:JsonText, $script:JsonIndex, $literal, 0, $literal.Length) -eq 0) {
            $script:JsonIndex += $literal.Length
            $kind = 'Boolean'
            if ($literal -eq 'null') { $kind = 'Null' }
            return [pscustomobject]@{ Kind = $kind; Start = $valueStart; End = $script:JsonIndex }
        }
    }
    $remainingText = $script:JsonText.Substring($script:JsonIndex)
    $numberMatch = [regex]::Match($remainingText, '\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')
    if ($numberMatch.Success) {
        $script:JsonIndex += $numberMatch.Length
        return [pscustomobject]@{ Kind = 'Number'; Start = $valueStart; End = $script:JsonIndex }
    }
    throw 'Malformed JSON value.'
}

function Prepare-JsonFile {
    param(
        [string]$Path,
        [string]$NewVersion,
        [System.Text.UTF8Encoding]$Utf8
    )

    if (-not [System.IO.File]::Exists($Path)) {
        throw "Required file is missing: $Path"
    }
    $attributes = [System.IO.File]::GetAttributes($Path)
    if (($attributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or
        ($attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Expected a regular file: $Path"
    }

    $originalBytes = [System.IO.File]::ReadAllBytes($Path)
    $bomLength = 0
    if ($originalBytes.Length -ge 3 -and $originalBytes[0] -eq 239 -and $originalBytes[1] -eq 187 -and $originalBytes[2] -eq 191) {
        $bomLength = 3
    }
    $jsonText = $Utf8.GetString($originalBytes, $bomLength, $originalBytes.Length - $bomLength)
    $script:JsonText = $jsonText
    $script:JsonIndex = 0
    $script:VersionPropertyFound = $false
    $script:VersionIsString = $true
    $script:VersionValueStart = -1
    $script:VersionValueEnd = -1

    Skip-JsonWhitespace
    if ($script:JsonIndex -ge $script:JsonText.Length -or [char]$script:JsonText[$script:JsonIndex] -ne '{') {
        throw "Malformed JSON object in: $Path"
    }
    $rootValue = Read-JsonObject -IsRoot:$true
    Skip-JsonWhitespace
    if ($script:JsonIndex -ne $script:JsonText.Length -or $rootValue.Kind -ne 'Object') {
        throw "Malformed JSON object in: $Path"
    }
    if (-not $script:VersionPropertyFound) {
        throw "Top-level string version is missing in: $Path"
    }
    if (-not $script:VersionIsString -or $script:VersionValueStart -lt 0) {
        throw "Top-level version is not a string in: $Path"
    }

    $prefixText = $jsonText.Substring(0, $script:VersionValueStart)
    $oldValueText = $jsonText.Substring($script:VersionValueStart, $script:VersionValueEnd - $script:VersionValueStart)
    $prefixByteLength = $bomLength + $Utf8.GetByteCount($prefixText)
    $oldValueByteLength = $Utf8.GetByteCount($oldValueText)
    $replacementBytes = $Utf8.GetBytes('"' + $NewVersion + '"')
    $newLength = $prefixByteLength + $replacementBytes.Length + ($originalBytes.Length - $prefixByteLength - $oldValueByteLength)
    $updatedBytes = New-Object byte[] $newLength
    if ($prefixByteLength -gt 0) {
        [System.Buffer]::BlockCopy($originalBytes, 0, $updatedBytes, 0, $prefixByteLength)
    }
    [System.Buffer]::BlockCopy($replacementBytes, 0, $updatedBytes, $prefixByteLength, $replacementBytes.Length)
    $suffixSource = $prefixByteLength + $oldValueByteLength
    $suffixLength = $originalBytes.Length - $suffixSource
    if ($suffixLength -gt 0) {
        [System.Buffer]::BlockCopy($originalBytes, $suffixSource, $updatedBytes, $prefixByteLength + $replacementBytes.Length, $suffixLength)
    }
    return [pscustomobject]@{ Path = $Path; Bytes = $updatedBytes }
}

try {
    if ($args.Count -ne 2) {
        throw 'Usage: solution.ps1 ROOT VERSION'
    }
    $rootArgument = [string]$args[0]
    $requestedVersion = [string]$args[1]
    if (-not [regex]::IsMatch($requestedVersion, '\A[0-9]+(?:\.[0-9]+)+\z')) {
        throw 'VERSION must be a dotted numeric version.'
    }
    if ([string]::IsNullOrWhiteSpace($rootArgument)) {
        throw 'ROOT must be a directory path.'
    }
    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw "ROOT directory is missing: $rootPath"
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link.'
    }

    $utf8Encoding = [System.Text.UTF8Encoding]::new($false, $true)
    $appPath = [System.IO.Path]::Combine($rootPath, 'app.json')
    $libPath = [System.IO.Path]::Combine($rootPath, 'lib.json')
    $preparedApp = Prepare-JsonFile -Path $appPath -NewVersion $requestedVersion -Utf8 $utf8Encoding
    $preparedLib = Prepare-JsonFile -Path $libPath -NewVersion $requestedVersion -Utf8 $utf8Encoding

    [System.IO.File]::WriteAllBytes($preparedApp.Path, $preparedApp.Bytes)
    [System.IO.File]::WriteAllBytes($preparedLib.Path, $preparedLib.Bytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
