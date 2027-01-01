if ($args.Count -ne 2) {
    [Console]::Error.WriteLine('Expected exactly two arguments: ROOT and VERSION.')
    exit 1
}

$rootArgument = [string]$args[0]
$versionArgument = [string]$args[1]

function Stop-WithError {
    param([string]$Message)
    throw $Message
}

function Skip-JsonWhitespace {
    while ($script:JpPosition -lt $script:JpLength) {
        $codePoint = [int][char]$script:JpText[$script:JpPosition]
        if ($codePoint -eq 32 -or $codePoint -eq 9 -or $codePoint -eq 10 -or $codePoint -eq 13) {
            $script:JpPosition = $script:JpPosition + 1
        }
        else {
            break
        }
    }
}

function Convert-JsonHexDigit {
    param([int]$CodePoint)
    if ($CodePoint -ge 48 -and $CodePoint -le 57) {
        return $CodePoint - 48
    }
    if ($CodePoint -ge 65 -and $CodePoint -le 70) {
        return $CodePoint - 55
    }
    if ($CodePoint -ge 97 -and $CodePoint -le 102) {
        return $CodePoint - 87
    }
    Stop-WithError 'Invalid hexadecimal digit in JSON string.'
}

function Read-JsonString {
    if ($script:JpPosition -ge $script:JpLength) {
        Stop-WithError 'Unexpected end of JSON input.'
    }
    $tokenStart = $script:JpPosition
    $startCode = [int][char]$script:JpText[$tokenStart]
    if ($startCode -ne 34) {
        Stop-WithError 'Expected a JSON string.'
    }
    $script:JpPosition = $tokenStart + 1
    $builder = New-Object -TypeName 'System.Text.StringBuilder'

    while ($true) {
        if ($script:JpPosition -ge $script:JpLength) {
            Stop-WithError 'Unterminated JSON string.'
        }
        $currentChar = $script:JpText[$script:JpPosition]
        $currentCode = [int][char]$currentChar

        if ($currentCode -eq 34) {
            $script:JpPosition = $script:JpPosition + 1
            $script:JpLastStringStart = $tokenStart
            $script:JpLastStringEnd = $script:JpPosition
            return $builder.ToString()
        }

        if ($currentCode -eq 92) {
            $script:JpPosition = $script:JpPosition + 1
            if ($script:JpPosition -ge $script:JpLength) {
                Stop-WithError 'Unterminated escape sequence in JSON string.'
            }
            $escapeCode = [int][char]$script:JpText[$script:JpPosition]
            $script:JpPosition = $script:JpPosition + 1

            if ($escapeCode -eq 34) {
                [void]$builder.Append([char]34)
            }
            elseif ($escapeCode -eq 92) {
                [void]$builder.Append([char]92)
            }
            elseif ($escapeCode -eq 47) {
                [void]$builder.Append([char]47)
            }
            elseif ($escapeCode -eq 98) {
                [void]$builder.Append([char]8)
            }
            elseif ($escapeCode -eq 102) {
                [void]$builder.Append([char]12)
            }
            elseif ($escapeCode -eq 110) {
                [void]$builder.Append([char]10)
            }
            elseif ($escapeCode -eq 114) {
                [void]$builder.Append([char]13)
            }
            elseif ($escapeCode -eq 116) {
                [void]$builder.Append([char]9)
            }
            elseif ($escapeCode -eq 117) {
                if (($script:JpPosition + 4) -gt $script:JpLength) {
                    Stop-WithError 'Incomplete unicode escape sequence in JSON string.'
                }
                $unicodeValue = 0
                $hexIndex = 0
                while ($hexIndex -lt 4) {
                    $hexCode = [int][char]$script:JpText[$script:JpPosition]
                    $hexDigit = Convert-JsonHexDigit $hexCode
                    $unicodeValue = ($unicodeValue * 16) + $hexDigit
                    $script:JpPosition = $script:JpPosition + 1
                    $hexIndex = $hexIndex + 1
                }
                [void]$builder.Append([char]$unicodeValue)
            }
            else {
                Stop-WithError 'Invalid escape sequence in JSON string.'
            }
        }
        else {
            if ($currentCode -lt 32) {
                Stop-WithError 'Unescaped control character in JSON string.'
            }
            [void]$builder.Append([char]$currentCode)
            $script:JpPosition = $script:JpPosition + 1
        }
    }
}

function Read-JsonNumber {
    $numberLength = $script:JpLength
    $numberPosition = $script:JpPosition

    if ($numberPosition -lt $numberLength -and [int][char]$script:JpText[$numberPosition] -eq 45) {
        $numberPosition = $numberPosition + 1
    }
    if ($numberPosition -ge $numberLength) {
        Stop-WithError 'Invalid JSON number.'
    }

    $integerCode = [int][char]$script:JpText[$numberPosition]
    if ($integerCode -eq 48) {
        $numberPosition = $numberPosition + 1
        if ($numberPosition -lt $numberLength) {
            $afterZeroCode = [int][char]$script:JpText[$numberPosition]
            if ($afterZeroCode -ge 48 -and $afterZeroCode -le 57) {
                Stop-WithError 'Leading zero in JSON number.'
            }
        }
    }
    elseif ($integerCode -ge 49 -and $integerCode -le 57) {
        $numberPosition = $numberPosition + 1
        while ($numberPosition -lt $numberLength) {
            $digitCode = [int][char]$script:JpText[$numberPosition]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $numberPosition = $numberPosition + 1
            }
            else {
                break
            }
        }
    }
    else {
        Stop-WithError 'Invalid JSON number.'
    }

    if ($numberPosition -lt $numberLength -and [int][char]$script:JpText[$numberPosition] -eq 46) {
        $numberPosition = $numberPosition + 1
        if ($numberPosition -ge $numberLength) {
            Stop-WithError 'Invalid fraction in JSON number.'
        }
        $fractionCode = [int][char]$script:JpText[$numberPosition]
        if ($fractionCode -lt 48 -or $fractionCode -gt 57) {
            Stop-WithError 'Invalid fraction in JSON number.'
        }
        while ($numberPosition -lt $numberLength) {
            $fractionDigitCode = [int][char]$script:JpText[$numberPosition]
            if ($fractionDigitCode -ge 48 -and $fractionDigitCode -le 57) {
                $numberPosition = $numberPosition + 1
            }
            else {
                break
            }
        }
    }

    if ($numberPosition -lt $numberLength) {
        $exponentCode = [int][char]$script:JpText[$numberPosition]
        if ($exponentCode -eq 101 -or $exponentCode -eq 69) {
            $numberPosition = $numberPosition + 1
            if ($numberPosition -lt $numberLength) {
                $signCode = [int][char]$script:JpText[$numberPosition]
                if ($signCode -eq 43 -or $signCode -eq 45) {
                    $numberPosition = $numberPosition + 1
                }
            }
            if ($numberPosition -ge $numberLength) {
                Stop-WithError 'Invalid exponent in JSON number.'
            }
            $exponentDigitCode = [int][char]$script:JpText[$numberPosition]
            if ($exponentDigitCode -lt 48 -or $exponentDigitCode -gt 57) {
                Stop-WithError 'Invalid exponent in JSON number.'
            }
            while ($numberPosition -lt $numberLength) {
                $nextExponentDigitCode = [int][char]$script:JpText[$numberPosition]
                if ($nextExponentDigitCode -ge 48 -and $nextExponentDigitCode -le 57) {
                    $numberPosition = $numberPosition + 1
                }
                else {
                    break
                }
            }
        }
    }

    $script:JpPosition = $numberPosition
}

function Read-JsonLiteral {
    param([string]$LiteralText)
    $remainingLength = $script:JpLength - $script:JpPosition
    if ($remainingLength -lt $LiteralText.Length) {
        Stop-WithError 'Invalid JSON literal.'
    }
    $actualText = $script:JpText.Substring($script:JpPosition, $LiteralText.Length)
    if (-not [string]::Equals($actualText, $LiteralText, [System.StringComparison]::Ordinal)) {
        Stop-WithError 'Invalid JSON literal.'
    }
    $script:JpPosition = $script:JpPosition + $LiteralText.Length
}

function Read-JsonValue {
    Skip-JsonWhitespace
    if ($script:JpPosition -ge $script:JpLength) {
        Stop-WithError 'Unexpected end of JSON input.'
    }
    $valueCode = [int][char]$script:JpText[$script:JpPosition]
    if ($valueCode -eq 34) {
        [void](Read-JsonString)
    }
    elseif ($valueCode -eq 123) {
        Read-JsonObject $false
    }
    elseif ($valueCode -eq 91) {
        Read-JsonArray
    }
    elseif ($valueCode -eq 116) {
        Read-JsonLiteral 'true'
    }
    elseif ($valueCode -eq 102) {
        Read-JsonLiteral 'false'
    }
    elseif ($valueCode -eq 110) {
        Read-JsonLiteral 'null'
    }
    elseif ($valueCode -eq 45 -or ($valueCode -ge 48 -and $valueCode -le 57)) {
        Read-JsonNumber
    }
    else {
        Stop-WithError 'Unexpected token in JSON value.'
    }
}

function Read-JsonArray {
    $script:JpPosition = $script:JpPosition + 1
    Skip-JsonWhitespace
    if ($script:JpPosition -ge $script:JpLength) {
        Stop-WithError 'Unterminated JSON array.'
    }
    if ([int][char]$script:JpText[$script:JpPosition] -eq 93) {
        $script:JpPosition = $script:JpPosition + 1
        return
    }

    while ($true) {
        Read-JsonValue
        Skip-JsonWhitespace
        if ($script:JpPosition -ge $script:JpLength) {
            Stop-WithError 'Unterminated JSON array.'
        }
        $separatorCode = [int][char]$script:JpText[$script:JpPosition]
        if ($separatorCode -eq 44) {
            $script:JpPosition = $script:JpPosition + 1
            Skip-JsonWhitespace
            if ($script:JpPosition -ge $script:JpLength) {
                Stop-WithError 'Unterminated JSON array.'
            }
            if ([int][char]$script:JpText[$script:JpPosition] -eq 93) {
                Stop-WithError 'Trailing comma in JSON array.'
            }
        }
        elseif ($separatorCode -eq 93) {
            $script:JpPosition = $script:JpPosition + 1
            return
        }
        else {
            Stop-WithError 'Expected a comma or closing bracket in JSON array.'
        }
    }
}

function Read-JsonObject {
    param([bool]$IsTopLevel)
    $script:JpPosition = $script:JpPosition + 1
    Skip-JsonWhitespace
    if ($script:JpPosition -ge $script:JpLength) {
        Stop-WithError 'Unterminated JSON object.'
    }
    if ([int][char]$script:JpText[$script:JpPosition] -eq 125) {
        $script:JpPosition = $script:JpPosition + 1
        return
    }

    $seenKeys = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList @([System.StringComparer]::Ordinal)

    while ($true) {
        Skip-JsonWhitespace
        if ($script:JpPosition -ge $script:JpLength) {
            Stop-WithError 'Unterminated JSON object.'
        }
        if ([int][char]$script:JpText[$script:JpPosition] -ne 34) {
            Stop-WithError 'Expected a string key in JSON object.'
        }
        $keyName = [string](Read-JsonString)
        if (-not $seenKeys.Add($keyName)) {
            Stop-WithError 'Duplicate JSON object key.'
        }

        Skip-JsonWhitespace
        if ($script:JpPosition -ge $script:JpLength -or [int][char]$script:JpText[$script:JpPosition] -ne 58) {
            Stop-WithError 'Expected a colon in JSON object.'
        }
        $script:JpPosition = $script:JpPosition + 1
        Skip-JsonWhitespace

        if ($IsTopLevel -and [string]::Equals($keyName, 'version', [System.StringComparison]::Ordinal)) {
            if ($script:JpPosition -ge $script:JpLength -or [int][char]$script:JpText[$script:JpPosition] -ne 34) {
                Stop-WithError 'The top-level version field is not a string.'
            }
            $versionText = [string](Read-JsonString)
            if ($script:JpVersionFound) {
                Stop-WithError 'Duplicate JSON object key.'
            }
            $script:JpVersionFound = $true
            $script:JpVersionStart = $script:JpLastStringStart
            $script:JpVersionEnd = $script:JpLastStringEnd
            $unusedVersionText = $versionText
        }
        else {
            Read-JsonValue
        }

        Skip-JsonWhitespace
        if ($script:JpPosition -ge $script:JpLength) {
            Stop-WithError 'Unterminated JSON object.'
        }
        $objectSeparatorCode = [int][char]$script:JpText[$script:JpPosition]
        if ($objectSeparatorCode -eq 44) {
            $script:JpPosition = $script:JpPosition + 1
            Skip-JsonWhitespace
            if ($script:JpPosition -ge $script:JpLength) {
                Stop-WithError 'Unterminated JSON object.'
            }
            if ([int][char]$script:JpText[$script:JpPosition] -eq 125) {
                Stop-WithError 'Trailing comma in JSON object.'
            }
        }
        elseif ($objectSeparatorCode -eq 125) {
            $script:JpPosition = $script:JpPosition + 1
            return
        }
        else {
            Stop-WithError 'Expected a comma or closing brace in JSON object.'
        }
    }
}

function Get-TopLevelVersionSpan {
    param([string]$JsonText)
    $script:JpText = $JsonText
    $script:JpLength = $JsonText.Length
    $script:JpPosition = 0
    $script:JpLastStringStart = -1
    $script:JpLastStringEnd = -1
    $script:JpVersionFound = $false
    $script:JpVersionStart = -1
    $script:JpVersionEnd = -1

    Skip-JsonWhitespace
    if ($script:JpPosition -ge $script:JpLength) {
        Stop-WithError 'Empty JSON file.'
    }
    if ([int][char]$script:JpText[$script:JpPosition] -ne 123) {
        Stop-WithError 'The top-level JSON value must be an object.'
    }

    Read-JsonObject $true
    Skip-JsonWhitespace
    if ($script:JpPosition -ne $script:JpLength) {
        Stop-WithError 'Unexpected trailing characters in JSON.'
    }
    if (-not $script:JpVersionFound) {
        Stop-WithError 'Missing top-level version field.'
    }
    return @($script:JpVersionStart, $script:JpVersionEnd)
}

function Get-UpdatedJsonBytes {
    param(
        [byte[]]$RawBytes,
        [string]$NewVersion
    )

    $bomLength = 0
    if ($RawBytes.Length -ge 3) {
        if ($RawBytes[0] -eq 239 -and $RawBytes[1] -eq 187 -and $RawBytes[2] -eq 191) {
            $bomLength = 3
        }
    }

    $strictUtf8 = New-Object -TypeName 'System.Text.UTF8Encoding' -ArgumentList @($false, $true)
    $jsonText = $strictUtf8.GetString($RawBytes, $bomLength, $RawBytes.Length - $bomLength)
    $span = Get-TopLevelVersionSpan $jsonText
    $valueStart = [int]$span[0]
    $valueEnd = [int]$span[1]

    $updatedText = $jsonText.Substring(0, $valueStart) + '"' + $NewVersion + '"' + $jsonText.Substring($valueEnd)
    $updatedPayload = $strictUtf8.GetBytes($updatedText)

    if ($bomLength -eq 0) {
        $updatedBytes = $updatedPayload
    }
    else {
        $updatedBytes = New-Object -TypeName 'System.Byte[]' -ArgumentList @($bomLength + $updatedPayload.Length)
        [System.Array]::Copy($RawBytes, 0, $updatedBytes, 0, $bomLength)
        [System.Array]::Copy($updatedPayload, 0, $updatedBytes, $bomLength, $updatedPayload.Length)
    }

    return [pscustomobject]@{ UpdatedBytes = $updatedBytes }
}

try {
    if ([string]::IsNullOrEmpty($rootArgument)) {
        Stop-WithError 'ROOT must not be empty.'
    }
    if (-not [regex]::IsMatch($versionArgument, '\A[0-9]+(?:\.[0-9]+)+\z')) {
        Stop-WithError 'VERSION must be a dotted numeric version.'
    }

    if ([System.IO.Path]::IsPathRooted($rootArgument)) {
        $rootFullPath = [System.IO.Path]::GetFullPath($rootArgument)
    }
    else {
        $currentDirectoryPath = (Get-Location).ProviderPath
        $combinedRootPath = [System.IO.Path]::Combine($currentDirectoryPath, $rootArgument)
        $rootFullPath = [System.IO.Path]::GetFullPath($combinedRootPath)
    }

    if (-not [System.IO.Directory]::Exists($rootFullPath)) {
        Stop-WithError 'ROOT is not an existing directory.'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootFullPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Stop-WithError 'ROOT must not be a link.'
    }

    $inputFileNames = @('app.json', 'lib.json')
    $filePaths = @()
    $rawFileBytes = @()
    $index = 0
    while ($index -lt $inputFileNames.Length) {
        $filePath = [System.IO.Path]::Combine($rootFullPath, $inputFileNames[$index])
        if (-not [System.IO.File]::Exists($filePath)) {
            Stop-WithError ('Missing required file: ' + $inputFileNames[$index])
        }
        $fileAttributes = [System.IO.File]::GetAttributes($filePath)
        if (($fileAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
            Stop-WithError ('Required path is not a file: ' + $inputFileNames[$index])
        }
        if (($fileAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            Stop-WithError ('Required file must not be a link: ' + $inputFileNames[$index])
        }
        if (($fileAttributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
            Stop-WithError ('Required file is read-only: ' + $inputFileNames[$index])
        }
        $filePaths += $filePath
        $rawFileBytes += ,([System.IO.File]::ReadAllBytes($filePath))
        $index = $index + 1
    }

    $updatedFileBytes = @()
    $index = 0
    while ($index -lt $inputFileNames.Length) {
        $conversionResult = Get-UpdatedJsonBytes -RawBytes $rawFileBytes[$index] -NewVersion $versionArgument
        $updatedFileBytes += ,($conversionResult.UpdatedBytes)
        $index = $index + 1
    }

    $index = 0
    while ($index -lt $inputFileNames.Length) {
        [System.IO.File]::WriteAllBytes($filePaths[$index], $updatedFileBytes[$index])
        $index = $index + 1
    }

    exit 0
}
catch {
    [Console]::Error.WriteLine('Error: ' + $_.Exception.Message)
    exit 1
}
