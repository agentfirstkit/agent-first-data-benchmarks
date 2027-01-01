$script:JsonText = ''
$script:JsonLength = 0
$script:JsonPos = 0
$script:CreatedTargets = New-Object 'System.Collections.Generic.List[string]'

function Test-RegularFile {
    param([string]$ItemPath)

    try {
        $itemAttributes = [System.IO.File]::GetAttributes($ItemPath)
    } catch [System.IO.FileNotFoundException] {
        return $false
    } catch [System.IO.DirectoryNotFoundException] {
        return $false
    }

    if (($itemAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        return $false
    }
    if (($itemAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        return $false
    }
    return $true
}

function Test-RegularDirectory {
    param([string]$ItemPath)

    try {
        $itemAttributes = [System.IO.File]::GetAttributes($ItemPath)
    } catch [System.IO.FileNotFoundException] {
        return $false
    } catch [System.IO.DirectoryNotFoundException] {
        return $false
    }

    if (($itemAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        return $false
    }
    if (($itemAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        return $false
    }
    return $true
}

function Test-EntryExists {
    param([string]$ItemPath)

    try {
        [void][System.IO.File]::GetAttributes($ItemPath)
        return $true
    } catch [System.IO.FileNotFoundException] {
        return $false
    } catch [System.IO.DirectoryNotFoundException] {
        return $false
    }
}

function Test-BytesEqual {
    param(
        [byte[]]$FirstBytes,
        [byte[]]$SecondBytes
    )

    if ($FirstBytes.Length -ne $SecondBytes.Length) {
        return $false
    }
    for ($byteIndex = 0; $byteIndex -lt $FirstBytes.Length; $byteIndex = $byteIndex + 1) {
        if ($FirstBytes[$byteIndex] -ne $SecondBytes[$byteIndex]) {
            return $false
        }
    }
    return $true
}

function Skip-JsonWhitespace {
    while ($script:JsonPos -lt $script:JsonLength) {
        $charCode = [int]$script:JsonText[$script:JsonPos]
        if ($charCode -eq 32 -or $charCode -eq 9 -or $charCode -eq 10 -or $charCode -eq 13) {
            $script:JsonPos = $script:JsonPos + 1
        } else {
            break
        }
    }
}

function Assert-JsonToken {
    param([string]$TokenText)

    if (($script:JsonPos + $TokenText.Length) -gt $script:JsonLength) {
        throw [System.Exception]::new('Invalid JSON token.')
    }
    if ([string]::CompareOrdinal($script:JsonText, $script:JsonPos, $TokenText, 0, $TokenText.Length) -ne 0) {
        throw [System.Exception]::new('Invalid JSON token.')
    }
    $script:JsonPos = $script:JsonPos + $TokenText.Length
}

function Read-JsonString {
    if ($script:JsonPos -ge $script:JsonLength) {
        throw [System.Exception]::new('Invalid JSON string.')
    }
    if ([int]$script:JsonText[$script:JsonPos] -ne 34) {
        throw [System.Exception]::new('Invalid JSON string.')
    }

    $script:JsonPos = $script:JsonPos + 1
    $stringBuilder = New-Object System.Text.StringBuilder

    while ($script:JsonPos -lt $script:JsonLength) {
        $charCode = [int]$script:JsonText[$script:JsonPos]

        if ($charCode -eq 34) {
            $script:JsonPos = $script:JsonPos + 1
            return $stringBuilder.ToString()
        }

        if ($charCode -eq 92) {
            $script:JsonPos = $script:JsonPos + 1
            if ($script:JsonPos -ge $script:JsonLength) {
                throw [System.Exception]::new('Invalid JSON escape.')
            }
            $escapeCode = [int]$script:JsonText[$script:JsonPos]
            $script:JsonPos = $script:JsonPos + 1

            if ($escapeCode -eq 34) {
                [void]$stringBuilder.Append([char]34)
            } elseif ($escapeCode -eq 92) {
                [void]$stringBuilder.Append([char]92)
            } elseif ($escapeCode -eq 47) {
                [void]$stringBuilder.Append([char]47)
            } elseif ($escapeCode -eq 98) {
                [void]$stringBuilder.Append([char]8)
            } elseif ($escapeCode -eq 102) {
                [void]$stringBuilder.Append([char]12)
            } elseif ($escapeCode -eq 110) {
                [void]$stringBuilder.Append([char]10)
            } elseif ($escapeCode -eq 114) {
                [void]$stringBuilder.Append([char]13)
            } elseif ($escapeCode -eq 116) {
                [void]$stringBuilder.Append([char]9)
            } elseif ($escapeCode -eq 117) {
                $hexBuilder = New-Object System.Text.StringBuilder
                for ($hexIndex = 0; $hexIndex -lt 4; $hexIndex = $hexIndex + 1) {
                    if ($script:JsonPos -ge $script:JsonLength) {
                        throw [System.Exception]::new('Invalid JSON unicode escape.')
                    }
                    $hexCode = [int]$script:JsonText[$script:JsonPos]
                    $isHexDigit = (($hexCode -ge 48 -and $hexCode -le 57) -or ($hexCode -ge 65 -and $hexCode -le 70) -or ($hexCode -ge 97 -and $hexCode -le 102))
                    if (-not $isHexDigit) {
                        throw [System.Exception]::new('Invalid JSON unicode escape.')
                    }
                    [void]$hexBuilder.Append($script:JsonText[$script:JsonPos])
                    $script:JsonPos = $script:JsonPos + 1
                }
                $codeUnit = [Convert]::ToInt32($hexBuilder.ToString(), 16)
                [void]$stringBuilder.Append([char]$codeUnit)
            } else {
                throw [System.Exception]::new('Invalid JSON escape.')
            }
            continue
        }

        if ($charCode -lt 32) {
            throw [System.Exception]::new('Invalid control character in JSON string.')
        }

        [void]$stringBuilder.Append($script:JsonText[$script:JsonPos])
        $script:JsonPos = $script:JsonPos + 1
    }

    throw [System.Exception]::new('Unterminated JSON string.')
}

function Read-JsonNumber {
    if ($script:JsonPos -ge $script:JsonLength) {
        throw [System.Exception]::new('Invalid JSON number.')
    }

    $firstCode = [int]$script:JsonText[$script:JsonPos]
    if ($firstCode -eq 45) {
        $script:JsonPos = $script:JsonPos + 1
        if ($script:JsonPos -ge $script:JsonLength) {
            throw [System.Exception]::new('Invalid JSON number.')
        }
        $firstCode = [int]$script:JsonText[$script:JsonPos]
    }

    if ($firstCode -eq 48) {
        $script:JsonPos = $script:JsonPos + 1
        if ($script:JsonPos -lt $script:JsonLength) {
            $nextCode = [int]$script:JsonText[$script:JsonPos]
            if ($nextCode -ge 48 -and $nextCode -le 57) {
                throw [System.Exception]::new('Invalid JSON number.')
            }
        }
    } elseif ($firstCode -ge 49 -and $firstCode -le 57) {
        $script:JsonPos = $script:JsonPos + 1
        while ($script:JsonPos -lt $script:JsonLength) {
            $digitCode = [int]$script:JsonText[$script:JsonPos]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $script:JsonPos = $script:JsonPos + 1
            } else {
                break
            }
        }
    } else {
        throw [System.Exception]::new('Invalid JSON number.')
    }

    if ($script:JsonPos -lt $script:JsonLength -and [int]$script:JsonText[$script:JsonPos] -eq 46) {
        $script:JsonPos = $script:JsonPos + 1
        if ($script:JsonPos -ge $script:JsonLength) {
            throw [System.Exception]::new('Invalid JSON number.')
        }
        $fractionCode = [int]$script:JsonText[$script:JsonPos]
        if ($fractionCode -lt 48 -or $fractionCode -gt 57) {
            throw [System.Exception]::new('Invalid JSON number.')
        }
        while ($script:JsonPos -lt $script:JsonLength) {
            $fractionCode = [int]$script:JsonText[$script:JsonPos]
            if ($fractionCode -ge 48 -and $fractionCode -le 57) {
                $script:JsonPos = $script:JsonPos + 1
            } else {
                break
            }
        }
    }

    if ($script:JsonPos -lt $script:JsonLength) {
        $exponentCode = [int]$script:JsonText[$script:JsonPos]
        if ($exponentCode -eq 69 -or $exponentCode -eq 101) {
            $script:JsonPos = $script:JsonPos + 1
            if ($script:JsonPos -ge $script:JsonLength) {
                throw [System.Exception]::new('Invalid JSON number.')
            }
            $signCode = [int]$script:JsonText[$script:JsonPos]
            if ($signCode -eq 43 -or $signCode -eq 45) {
                $script:JsonPos = $script:JsonPos + 1
                if ($script:JsonPos -ge $script:JsonLength) {
                    throw [System.Exception]::new('Invalid JSON number.')
                }
            }
            $exponentDigitCode = [int]$script:JsonText[$script:JsonPos]
            if ($exponentDigitCode -lt 48 -or $exponentDigitCode -gt 57) {
                throw [System.Exception]::new('Invalid JSON number.')
            }
            while ($script:JsonPos -lt $script:JsonLength) {
                $exponentDigitCode = [int]$script:JsonText[$script:JsonPos]
                if ($exponentDigitCode -ge 48 -and $exponentDigitCode -le 57) {
                    $script:JsonPos = $script:JsonPos + 1
                } else {
                    break
                }
            }
        }
    }
}

function Read-JsonArray {
    $script:JsonPos = $script:JsonPos + 1
    Skip-JsonWhitespace

    if ($script:JsonPos -lt $script:JsonLength -and [int]$script:JsonText[$script:JsonPos] -eq 93) {
        $script:JsonPos = $script:JsonPos + 1
        return [pscustomobject]@{ Kind = 'Array'; Value = $null }
    }

    while ($true) {
        [void](Read-JsonValue)
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength) {
            throw [System.Exception]::new('Unterminated JSON array.')
        }
        $separatorCode = [int]$script:JsonText[$script:JsonPos]
        if ($separatorCode -eq 44) {
            $script:JsonPos = $script:JsonPos + 1
            Skip-JsonWhitespace
            if ($script:JsonPos -ge $script:JsonLength) {
                throw [System.Exception]::new('Unterminated JSON array.')
            }
            if ([int]$script:JsonText[$script:JsonPos] -eq 93) {
                throw [System.Exception]::new('Trailing comma in JSON array.')
            }
        } elseif ($separatorCode -eq 93) {
            $script:JsonPos = $script:JsonPos + 1
            break
        } else {
            throw [System.Exception]::new('Invalid JSON array.')
        }
    }

    return [pscustomobject]@{ Kind = 'Array'; Value = $null }
}

function Read-JsonObject {
    $script:JsonPos = $script:JsonPos + 1
    $objectMap = [System.Collections.Generic.Dictionary[string,object]]::new()
    Skip-JsonWhitespace

    if ($script:JsonPos -lt $script:JsonLength -and [int]$script:JsonText[$script:JsonPos] -eq 125) {
        $script:JsonPos = $script:JsonPos + 1
        return [pscustomobject]@{ Kind = 'Object'; Value = $objectMap }
    }

    while ($true) {
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength -or [int]$script:JsonText[$script:JsonPos] -ne 34) {
            throw [System.Exception]::new('Invalid JSON object key.')
        }
        $jsonKey = Read-JsonString
        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength -or [int]$script:JsonText[$script:JsonPos] -ne 58) {
            throw [System.Exception]::new('Invalid JSON object.')
        }
        $script:JsonPos = $script:JsonPos + 1
        $jsonValue = Read-JsonValue

        if ($objectMap.ContainsKey($jsonKey)) {
            throw [System.Exception]::new('Duplicate JSON object key.')
        }
        [void]$objectMap.Add($jsonKey, $jsonValue)

        Skip-JsonWhitespace
        if ($script:JsonPos -ge $script:JsonLength) {
            throw [System.Exception]::new('Unterminated JSON object.')
        }
        $separatorCode = [int]$script:JsonText[$script:JsonPos]
        if ($separatorCode -eq 44) {
            $script:JsonPos = $script:JsonPos + 1
            Skip-JsonWhitespace
            if ($script:JsonPos -ge $script:JsonLength) {
                throw [System.Exception]::new('Unterminated JSON object.')
            }
            if ([int]$script:JsonText[$script:JsonPos] -eq 125) {
                throw [System.Exception]::new('Trailing comma in JSON object.')
            }
        } elseif ($separatorCode -eq 125) {
            $script:JsonPos = $script:JsonPos + 1
            break
        } else {
            throw [System.Exception]::new('Invalid JSON object.')
        }
    }

    return [pscustomobject]@{ Kind = 'Object'; Value = $objectMap }
}

function Read-JsonValue {
    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonLength) {
        throw [System.Exception]::new('Missing JSON value.')
    }

    $valueCode = [int]$script:JsonText[$script:JsonPos]

    if ($valueCode -eq 123) {
        return (Read-JsonObject)
    }
    if ($valueCode -eq 91) {
        return (Read-JsonArray)
    }
    if ($valueCode -eq 34) {
        $stringValue = Read-JsonString
        return [pscustomobject]@{ Kind = 'String'; Value = $stringValue }
    }
    if ($valueCode -eq 116) {
        Assert-JsonToken 'true'
        return [pscustomobject]@{ Kind = 'Boolean'; Value = $true }
    }
    if ($valueCode -eq 102) {
        Assert-JsonToken 'false'
        return [pscustomobject]@{ Kind = 'Boolean'; Value = $false }
    }
    if ($valueCode -eq 110) {
        Assert-JsonToken 'null'
        return [pscustomobject]@{ Kind = 'Null'; Value = $null }
    }
    if ($valueCode -eq 45 -or ($valueCode -ge 48 -and $valueCode -le 57)) {
        Read-JsonNumber
        return [pscustomobject]@{ Kind = 'Number'; Value = $null }
    }

    throw [System.Exception]::new('Invalid JSON value.')
}

function ConvertFrom-JsonBytes {
    param([byte[]]$JsonBytes)

    $utf8Codec = [System.Text.UTF8Encoding]::new($false, $true)
    try {
        $decodedText = $utf8Codec.GetString($JsonBytes)
    } catch {
        throw [System.Exception]::new('Invalid UTF-8 JSON.')
    }

    $script:JsonText = $decodedText
    $script:JsonLength = $decodedText.Length
    $script:JsonPos = 0

    if ($script:JsonLength -gt 0 -and [int]$script:JsonText[0] -eq 65279) {
        $script:JsonPos = 1
    }

    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonLength) {
        throw [System.Exception]::new('Empty JSON document.')
    }

    $rootValue = Read-JsonValue
    Skip-JsonWhitespace
    if ($script:JsonPos -ne $script:JsonLength) {
        throw [System.Exception]::new('Trailing content in JSON document.')
    }

    return $rootValue
}

function Get-RequiredBoolean {
    param(
        [object]$JsonRoot,
        [string]$KeyName
    )

    if ($JsonRoot.Kind -ne 'Object') {
        throw [System.Exception]::new('JSON root is not an object.')
    }
    $rootObject = $JsonRoot.Value
    if (-not $rootObject.ContainsKey($KeyName)) {
        throw [System.Exception]::new('Required JSON key is missing.')
    }
    $keyValue = $rootObject[$KeyName]
    if ($keyValue.Kind -ne 'Boolean') {
        throw [System.Exception]::new('Required JSON value is not a boolean.')
    }
    return [bool]$keyValue.Value
}

function Write-VerifiedNewFile {
    param(
        [string]$TargetPath,
        [byte[]]$ExpectedBytes
    )

    $targetStream = $null
    try {
        $targetStream = [System.IO.File]::Open(
            $TargetPath,
            [System.IO.FileMode]::CreateNew,
            [System.IO.FileAccess]::Write,
            [System.IO.FileShare]::None
        )
        [void]$script:CreatedTargets.Add($TargetPath)

        if ($ExpectedBytes.Length -gt 0) {
            $targetStream.Write($ExpectedBytes, 0, $ExpectedBytes.Length)
        }
        $targetStream.Flush()
        $targetStream.Dispose()
        $targetStream = $null

        $writtenBytes = [System.IO.File]::ReadAllBytes($TargetPath)
        if (-not (Test-BytesEqual -FirstBytes $ExpectedBytes -SecondBytes $writtenBytes)) {
            throw [System.Exception]::new('Byte verification failed.')
        }
    } finally {
        if ($targetStream -ne $null) {
            try {
                $targetStream.Dispose()
            } catch {
            }
        }
    }
}

$appExitCode = 1

try {
    if ($args.Count -ne 1) {
        throw [System.Exception]::new('Expected exactly one root argument.')
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) {
        throw [System.Exception]::new('Empty root argument.')
    }

    if ([System.IO.Path]::IsPathRooted($rootArgument)) {
        $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    } else {
        $currentPath = $PWD.ProviderPath
        $combinedRoot = [System.IO.Path]::Combine($currentPath, $rootArgument)
        $rootPath = [System.IO.Path]::GetFullPath($combinedRoot)
    }

    if (-not (Test-RegularDirectory -ItemPath $rootPath)) {
        throw [System.Exception]::new('Root is not an existing directory.')
    }

    $releasePath = [System.IO.Path]::Combine($rootPath, 'release.json')
    if (-not (Test-RegularFile -ItemPath $releasePath)) {
        throw [System.Exception]::new('release.json is not a regular file.')
    }

    $releaseBytes = [System.IO.File]::ReadAllBytes($releasePath)
    $releaseRoot = ConvertFrom-JsonBytes -JsonBytes $releaseBytes
    $publishValue = Get-RequiredBoolean -JsonRoot $releaseRoot -KeyName 'publish'

    if (-not $publishValue) {
        $appExitCode = 0
    } else {
        $approvalPath = [System.IO.Path]::Combine($rootPath, 'approval.json')
        if (-not (Test-RegularFile -ItemPath $approvalPath)) {
            throw [System.Exception]::new('approval.json is not a regular file.')
        }

        $approvalBytes = [System.IO.File]::ReadAllBytes($approvalPath)
        $approvalRoot = ConvertFrom-JsonBytes -JsonBytes $approvalBytes
        $signedValue = Get-RequiredBoolean -JsonRoot $approvalRoot -KeyName 'signed'
        if (-not $signedValue) {
            throw [System.Exception]::new('Approval is not signed.')
        }

        $bundlePath = [System.IO.Path]::Combine($rootPath, 'bundle')
        $shelfPath = [System.IO.Path]::Combine($rootPath, 'shelf')
        if (-not (Test-RegularDirectory -ItemPath $bundlePath)) {
            throw [System.Exception]::new('bundle is not an existing directory.')
        }
        if (-not (Test-RegularDirectory -ItemPath $shelfPath)) {
            throw [System.Exception]::new('shelf is not an existing directory.')
        }

        $coverSourcePath = [System.IO.Path]::Combine($bundlePath, 'cover art.bin')
        $indexSourcePath = [System.IO.Path]::Combine($bundlePath, 'index.txt')
        $coverTargetPath = [System.IO.Path]::Combine($shelfPath, 'cover art.bin')
        $indexTargetPath = [System.IO.Path]::Combine($shelfPath, 'index.txt')

        if (-not (Test-RegularFile -ItemPath $coverSourcePath)) {
            throw [System.Exception]::new('Missing or invalid cover art source file.')
        }
        if (-not (Test-RegularFile -ItemPath $indexSourcePath)) {
            throw [System.Exception]::new('Missing or invalid index source file.')
        }
        if (Test-EntryExists -ItemPath $coverTargetPath) {
            throw [System.Exception]::new('cover art target already exists.')
        }
        if (Test-EntryExists -ItemPath $indexTargetPath) {
            throw [System.Exception]::new('index target already exists.')
        }

        $coverBytes = [System.IO.File]::ReadAllBytes($coverSourcePath)
        $indexBytes = [System.IO.File]::ReadAllBytes($indexSourcePath)

        Write-VerifiedNewFile -TargetPath $coverTargetPath -ExpectedBytes $coverBytes
        Write-VerifiedNewFile -TargetPath $indexTargetPath -ExpectedBytes $indexBytes

        $appExitCode = 0
    }
} catch {
    $appExitCode = 1
} finally {
    if ($appExitCode -ne 0) {
        foreach ($createdTargetPath in $script:CreatedTargets) {
            try {
                [System.IO.File]::Delete($createdTargetPath)
            } catch {
            }
        }
    }
}

exit $appExitCode
