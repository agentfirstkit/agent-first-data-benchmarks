$ErrorActionPreference = 'Stop'

$script:jText = ''
$script:jLen = 0
$script:jPos = 0
$script:syncSeen = $false
$script:syncBad = $false
$script:enabledSeen = $false
$script:enabledBad = $false
$script:targetStart = -1
$script:targetIsTrue = $false

function Skip-JsonWhitespace {
    while ($script:jPos -lt $script:jLen) {
        $wsCode = [int][char]$script:jText[$script:jPos]
        if ($wsCode -eq 32 -or $wsCode -eq 9 -or $wsCode -eq 10 -or $wsCode -eq 13) {
            $script:jPos = $script:jPos + 1
        } else {
            break
        }
    }
}

function Read-JsonString {
    if ($script:jPos -ge $script:jLen) { throw 'Unterminated string' }
    if ([int][char]$script:jText[$script:jPos] -ne 34) { throw 'Expected string' }
    $script:jPos = $script:jPos + 1
    $builder = New-Object System.Text.StringBuilder
    while ($true) {
        if ($script:jPos -ge $script:jLen) { throw 'Unterminated string' }
        $character = $script:jText[$script:jPos]
        $charCode = [int][char]$character
        if ($charCode -eq 34) {
            $script:jPos = $script:jPos + 1
            return $builder.ToString()
        }
        if ($charCode -eq 92) {
            $script:jPos = $script:jPos + 1
            if ($script:jPos -ge $script:jLen) { throw 'Unterminated escape' }
            $escapeCharacter = $script:jText[$script:jPos]
            $escapeCode = [int][char]$escapeCharacter
            if ($escapeCode -eq 117) {
                if (($script:jPos + 4) -ge $script:jLen) { throw 'Short unicode escape' }
                $hexStart = $script:jPos + 1
                for ($hexIndex = 0; $hexIndex -lt 4; $hexIndex++) {
                    $hexCode = [int][char]$script:jText[$hexStart + $hexIndex]
                    $isHex = (($hexCode -ge 48 -and $hexCode -le 57) -or ($hexCode -ge 65 -and $hexCode -le 70) -or ($hexCode -ge 97 -and $hexCode -le 102))
                    if (-not $isHex) { throw 'Invalid unicode escape' }
                }
                $hexText = $script:jText.Substring($hexStart, 4)
                $codeUnit = [Convert]::ToInt32($hexText, 16)
                [void]$builder.Append([char]$codeUnit)
                $script:jPos = $script:jPos + 5
            } else {
                if ($escapeCode -eq 34) { [void]$builder.Append([char]34) }
                elseif ($escapeCode -eq 92) { [void]$builder.Append([char]92) }
                elseif ($escapeCode -eq 47) { [void]$builder.Append([char]47) }
                elseif ($escapeCode -eq 98) { [void]$builder.Append([char]8) }
                elseif ($escapeCode -eq 102) { [void]$builder.Append([char]12) }
                elseif ($escapeCode -eq 110) { [void]$builder.Append([char]10) }
                elseif ($escapeCode -eq 114) { [void]$builder.Append([char]13) }
                elseif ($escapeCode -eq 116) { [void]$builder.Append([char]9) }
                else { throw 'Invalid escape' }
                $script:jPos = $script:jPos + 1
            }
            continue
        }
        if ($charCode -lt 32) { throw 'Unescaped control character' }
        [void]$builder.Append($character)
        $script:jPos = $script:jPos + 1
    }
}

function Read-JsonNumber {
    if ([int][char]$script:jText[$script:jPos] -eq 45) {
        $script:jPos = $script:jPos + 1
        if ($script:jPos -ge $script:jLen) { throw 'Invalid number' }
    }
    $firstCode = [int][char]$script:jText[$script:jPos]
    if ($firstCode -eq 48) {
        $script:jPos = $script:jPos + 1
    } elseif ($firstCode -ge 49 -and $firstCode -le 57) {
        $script:jPos = $script:jPos + 1
        while ($script:jPos -lt $script:jLen) {
            $digitCode = [int][char]$script:jText[$script:jPos]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $script:jPos = $script:jPos + 1
            } else {
                break
            }
        }
    } else {
        throw 'Invalid number'
    }
    if ($script:jPos -lt $script:jLen -and [int][char]$script:jText[$script:jPos] -eq 46) {
        $script:jPos = $script:jPos + 1
        if ($script:jPos -ge $script:jLen) { throw 'Invalid number fraction' }
        $fractionCode = [int][char]$script:jText[$script:jPos]
        if (-not ($fractionCode -ge 48 -and $fractionCode -le 57)) { throw 'Invalid number fraction' }
        while ($script:jPos -lt $script:jLen) {
            $fractionCode = [int][char]$script:jText[$script:jPos]
            if ($fractionCode -ge 48 -and $fractionCode -le 57) {
                $script:jPos = $script:jPos + 1
            } else {
                break
            }
        }
    }
    if ($script:jPos -lt $script:jLen) {
        $expCode = [int][char]$script:jText[$script:jPos]
        if ($expCode -eq 101 -or $expCode -eq 69) {
            $script:jPos = $script:jPos + 1
            if ($script:jPos -lt $script:jLen) {
                $signCode = [int][char]$script:jText[$script:jPos]
                if ($signCode -eq 43 -or $signCode -eq 45) {
                    $script:jPos = $script:jPos + 1
                }
            }
            if ($script:jPos -ge $script:jLen) { throw 'Invalid number exponent' }
            $expDigitCode = [int][char]$script:jText[$script:jPos]
            if (-not ($expDigitCode -ge 48 -and $expDigitCode -le 57)) { throw 'Invalid number exponent' }
            while ($script:jPos -lt $script:jLen) {
                $expDigitCode = [int][char]$script:jText[$script:jPos]
                if ($expDigitCode -ge 48 -and $expDigitCode -le 57) {
                    $script:jPos = $script:jPos + 1
                } else {
                    break
                }
            }
        }
    }
}

function Read-JsonLiteral {
    param([string]$Expected)
    $expectedLength = $Expected.Length
    if (($script:jPos + $expectedLength) -gt $script:jLen) { throw 'Invalid literal' }
    if ([string]::CompareOrdinal($script:jText, $script:jPos, $Expected, 0, $expectedLength) -ne 0) { throw 'Invalid literal' }
    $script:jPos = $script:jPos + $expectedLength
}

function Read-JsonValue {
    param([int]$Context)
    Skip-JsonWhitespace
    if ($script:jPos -ge $script:jLen) { throw 'Unexpected end of JSON' }
    $valueCode = [int][char]$script:jText[$script:jPos]

    if ($Context -eq 2) {
        if ($valueCode -eq 123) {
            Read-JsonObject 2
        } else {
            $script:syncBad = $true
            Read-JsonValue 0
        }
        return
    }

    if ($Context -eq 3) {
        if ($valueCode -eq 116) {
            $literalStart = $script:jPos
            Read-JsonLiteral 'true'
            $script:targetStart = $literalStart
            $script:targetIsTrue = $true
        } elseif ($valueCode -eq 102) {
            $literalStart = $script:jPos
            Read-JsonLiteral 'false'
            $script:targetStart = $literalStart
            $script:targetIsTrue = $false
        } else {
            $script:enabledBad = $true
            Read-JsonValue 0
        }
        return
    }

    if ($valueCode -eq 123) {
        Read-JsonObject 0
    } elseif ($valueCode -eq 91) {
        Read-JsonArray
    } elseif ($valueCode -eq 34) {
        [void](Read-JsonString)
    } elseif ($valueCode -eq 116) {
        Read-JsonLiteral 'true'
    } elseif ($valueCode -eq 102) {
        Read-JsonLiteral 'false'
    } elseif ($valueCode -eq 110) {
        Read-JsonLiteral 'null'
    } elseif ($valueCode -eq 45 -or ($valueCode -ge 48 -and $valueCode -le 57)) {
        Read-JsonNumber
    } else {
        throw 'Invalid JSON value'
    }
}

function Read-JsonObject {
    param([int]$Context)
    $script:jPos = $script:jPos + 1
    $seenKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    Skip-JsonWhitespace
    if ($script:jPos -lt $script:jLen -and [int][char]$script:jText[$script:jPos] -eq 125) {
        $script:jPos = $script:jPos + 1
        return
    }
    while ($true) {
        Skip-JsonWhitespace
        if ($script:jPos -ge $script:jLen) { throw 'Unterminated object' }
        if ([int][char]$script:jText[$script:jPos] -ne 34) { throw 'Expected object key' }
        $keyName = Read-JsonString
        if (-not $seenKeys.Add($keyName)) { throw 'Duplicate object key' }
        Skip-JsonWhitespace
        if ($script:jPos -ge $script:jLen -or [int][char]$script:jText[$script:jPos] -ne 58) { throw 'Expected colon' }
        $script:jPos = $script:jPos + 1
        Skip-JsonWhitespace
        if ($Context -eq 1 -and $keyName -ceq 'sync') {
            $script:syncSeen = $true
            Read-JsonValue 2
        } elseif ($Context -eq 2 -and $keyName -ceq 'enabled') {
            $script:enabledSeen = $true
            Read-JsonValue 3
        } else {
            Read-JsonValue 0
        }
        Skip-JsonWhitespace
        if ($script:jPos -ge $script:jLen) { throw 'Unterminated object' }
        $separatorCode = [int][char]$script:jText[$script:jPos]
        if ($separatorCode -eq 44) {
            $script:jPos = $script:jPos + 1
            continue
        }
        if ($separatorCode -eq 125) {
            $script:jPos = $script:jPos + 1
            return
        }
        throw 'Expected comma or closing brace'
    }
}

function Read-JsonArray {
    $script:jPos = $script:jPos + 1
    Skip-JsonWhitespace
    if ($script:jPos -lt $script:jLen -and [int][char]$script:jText[$script:jPos] -eq 93) {
        $script:jPos = $script:jPos + 1
        return
    }
    while ($true) {
        Skip-JsonWhitespace
        if ($script:jPos -ge $script:jLen) { throw 'Unterminated array' }
        Read-JsonValue 0
        Skip-JsonWhitespace
        if ($script:jPos -ge $script:jLen) { throw 'Unterminated array' }
        $separatorCode = [int][char]$script:jText[$script:jPos]
        if ($separatorCode -eq 44) {
            $script:jPos = $script:jPos + 1
            continue
        }
        if ($separatorCode -eq 93) {
            $script:jPos = $script:jPos + 1
            return
        }
        throw 'Expected comma or closing bracket'
    }
}

try {
    if ($args.Count -ne 1) { throw 'Expected exactly one argument: ROOT' }
    $rootArgument = [string]$args[0]
    if ($rootArgument.Length -eq 0) { throw 'ROOT must not be empty' }
    if (-not [System.IO.Directory]::Exists($rootArgument)) { throw 'ROOT is not an existing directory' }
    $rootAttributes = [System.IO.File]::GetAttributes($rootArgument)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'ROOT must not be a link' }

    $settingsPath = [System.IO.Path]::Combine($rootArgument, 'settings.json')
    if (-not [System.IO.File]::Exists($settingsPath)) { throw 'settings.json is missing' }
    $settingsAttributes = [System.IO.File]::GetAttributes($settingsPath)
    if (($settingsAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) { throw 'settings.json is not a regular file' }
    if (($settingsAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'settings.json must not be a link' }

    $originalBytes = [System.IO.File]::ReadAllBytes($settingsPath)
    $textEncoding = $null
    $bomLength = 0

    if ($originalBytes.Length -ge 4 -and $originalBytes[0] -eq 255 -and $originalBytes[1] -eq 254 -and $originalBytes[2] -eq 0 -and $originalBytes[3] -eq 0) {
        $textEncoding = [System.Text.UTF32Encoding]::new($false, $false, $true)
        $bomLength = 4
    } elseif ($originalBytes.Length -ge 4 -and $originalBytes[0] -eq 0 -and $originalBytes[1] -eq 0 -and $originalBytes[2] -eq 254 -and $originalBytes[3] -eq 255) {
        $textEncoding = [System.Text.UTF32Encoding]::new($true, $false, $true)
        $bomLength = 4
    } elseif ($originalBytes.Length -ge 3 -and $originalBytes[0] -eq 239 -and $originalBytes[1] -eq 187 -and $originalBytes[2] -eq 191) {
        $textEncoding = [System.Text.UTF8Encoding]::new($false, $true)
        $bomLength = 3
    } elseif ($originalBytes.Length -ge 2 -and $originalBytes[0] -eq 255 -and $originalBytes[1] -eq 254) {
        $textEncoding = [System.Text.UnicodeEncoding]::new($false, $false, $true)
        $bomLength = 2
    } elseif ($originalBytes.Length -ge 2 -and $originalBytes[0] -eq 254 -and $originalBytes[1] -eq 255) {
        $textEncoding = [System.Text.UnicodeEncoding]::new($true, $false, $true)
        $bomLength = 2
    } elseif ($originalBytes.Length -ge 4 -and $originalBytes[1] -eq 0 -and $originalBytes[2] -eq 0 -and $originalBytes[3] -eq 0 -and ($originalBytes[0] -eq 32 -or $originalBytes[0] -eq 9 -or $originalBytes[0] -eq 10 -or $originalBytes[0] -eq 13 -or $originalBytes[0] -eq 123)) {
        $textEncoding = [System.Text.UTF32Encoding]::new($false, $false, $true)
        $bomLength = 0
    } elseif ($originalBytes.Length -ge 4 -and $originalBytes[0] -eq 0 -and $originalBytes[1] -eq 0 -and $originalBytes[2] -eq 0 -and ($originalBytes[3] -eq 32 -or $originalBytes[3] -eq 9 -or $originalBytes[3] -eq 10 -or $originalBytes[3] -eq 13 -or $originalBytes[3] -eq 123)) {
        $textEncoding = [System.Text.UTF32Encoding]::new($true, $false, $true)
        $bomLength = 0
    } elseif ($originalBytes.Length -ge 2 -and $originalBytes[1] -eq 0 -and ($originalBytes[0] -eq 32 -or $originalBytes[0] -eq 9 -or $originalBytes[0] -eq 10 -or $originalBytes[0] -eq 13 -or $originalBytes[0] -eq 123)) {
        $textEncoding = [System.Text.UnicodeEncoding]::new($false, $false, $true)
        $bomLength = 0
    } elseif ($originalBytes.Length -ge 2 -and $originalBytes[0] -eq 0 -and ($originalBytes[1] -eq 32 -or $originalBytes[1] -eq 9 -or $originalBytes[1] -eq 10 -or $originalBytes[1] -eq 13 -or $originalBytes[1] -eq 123)) {
        $textEncoding = [System.Text.UnicodeEncoding]::new($true, $false, $true)
        $bomLength = 0
    } else {
        $textEncoding = [System.Text.UTF8Encoding]::new($false, $true)
        $bomLength = 0
    }

    $documentText = $textEncoding.GetString($originalBytes, $bomLength, $originalBytes.Length - $bomLength)
    $script:jText = $documentText
    $script:jLen = $documentText.Length
    $script:jPos = 0

    Skip-JsonWhitespace
    if ($script:jPos -ge $script:jLen) { throw 'Empty JSON document' }
    if ([int][char]$script:jText[$script:jPos] -ne 123) { throw 'Root JSON value must be an object' }
    Read-JsonObject 1
    Skip-JsonWhitespace
    if ($script:jPos -ne $script:jLen) { throw 'Trailing content after JSON value' }

    if (-not $script:syncSeen) { throw 'Missing /sync' }
    if ($script:syncBad) { throw '/sync is not an object' }
    if (-not $script:enabledSeen) { throw 'Missing /sync/enabled' }
    if ($script:enabledBad) { throw '/sync/enabled is not a boolean' }
    if ($script:targetStart -lt 0) { throw 'Missing /sync/enabled' }

    if (-not $script:targetIsTrue) {
        $prefixCharacterCount = $script:targetStart
        $prefixByteCount = $bomLength + $textEncoding.GetByteCount($documentText.Substring(0, $prefixCharacterCount))
        $oldTokenByteCount = $textEncoding.GetByteCount('false')
        $replacementBytes = $textEncoding.GetBytes('true')
        $newLength = $originalBytes.Length - $oldTokenByteCount + $replacementBytes.Length
        $newBytes = New-Object byte[] $newLength
        [System.Array]::Copy($originalBytes, 0, $newBytes, 0, $prefixByteCount)
        [System.Array]::Copy($replacementBytes, 0, $newBytes, $prefixByteCount, $replacementBytes.Length)
        $suffixStart = $prefixByteCount + $oldTokenByteCount
        $suffixLength = $originalBytes.Length - $suffixStart
        if ($suffixLength -gt 0) {
            [System.Array]::Copy($originalBytes, $suffixStart, $newBytes, $prefixByteCount + $replacementBytes.Length, $suffixLength)
        }

        $outputStream = [System.IO.File]::Open($settingsPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try {
            $outputStream.SetLength(0)
            $outputStream.Write($newBytes, 0, $newBytes.Length)
            $outputStream.Flush()
        } finally {
            if ($null -ne $outputStream) { $outputStream.Dispose() }
        }
    }

    exit 0
} catch {
    $failure = $_.Exception
    if ($null -ne $failure -and $null -ne $failure.Message) {
        [Console]::Error.WriteLine('Error: ' + $failure.Message)
    } else {
        [Console]::Error.WriteLine('Error: invalid input')
    }
    exit 1
}
