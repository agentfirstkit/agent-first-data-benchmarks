$ErrorActionPreference = 'Stop'

$script:__jsonSrc = ''
$script:__jsonIdx = 0
$script:__jsonLen = 0
$script:__jsonValue = $null

function Skip-JsonWhitespace {
    while ($script:__jsonIdx -lt $script:__jsonLen) {
        $codePoint = [int]$script:__jsonSrc[$script:__jsonIdx]
        if ($codePoint -eq 32 -or $codePoint -eq 9 -or $codePoint -eq 10 -or $codePoint -eq 13) {
            $script:__jsonIdx = $script:__jsonIdx + 1
        } else {
            break
        }
    }
}

function Read-JsonString {
    if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: expected string' }
    if ([int]$script:__jsonSrc[$script:__jsonIdx] -ne 34) { throw 'Invalid JSON: expected string' }
    $script:__jsonIdx = $script:__jsonIdx + 1
    $builder = New-Object System.Text.StringBuilder
    while ($script:__jsonIdx -lt $script:__jsonLen) {
        $codePoint = [int]$script:__jsonSrc[$script:__jsonIdx]
        if ($codePoint -eq 34) {
            $script:__jsonIdx = $script:__jsonIdx + 1
            return $builder.ToString()
        }
        if ($codePoint -lt 32) { throw 'Invalid JSON: control character in string' }
        if ($codePoint -eq 92) {
            $script:__jsonIdx = $script:__jsonIdx + 1
            if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: bad escape' }
            $escCode = [int]$script:__jsonSrc[$script:__jsonIdx]
            if ($escCode -eq 34) {
                [void]$builder.Append([char]34)
                $script:__jsonIdx = $script:__jsonIdx + 1
            } elseif ($escCode -eq 92) {
                [void]$builder.Append([char]92)
                $script:__jsonIdx = $script:__jsonIdx + 1
            } elseif ($escCode -eq 47) {
                [void]$builder.Append([char]47)
                $script:__jsonIdx = $script:__jsonIdx + 1
            } elseif ($escCode -eq 98) {
                [void]$builder.Append([char]8)
                $script:__jsonIdx = $script:__jsonIdx + 1
            } elseif ($escCode -eq 102) {
                [void]$builder.Append([char]12)
                $script:__jsonIdx = $script:__jsonIdx + 1
            } elseif ($escCode -eq 110) {
                [void]$builder.Append([char]10)
                $script:__jsonIdx = $script:__jsonIdx + 1
            } elseif ($escCode -eq 114) {
                [void]$builder.Append([char]13)
                $script:__jsonIdx = $script:__jsonIdx + 1
            } elseif ($escCode -eq 116) {
                [void]$builder.Append([char]9)
                $script:__jsonIdx = $script:__jsonIdx + 1
            } elseif ($escCode -eq 117) {
                if (($script:__jsonIdx + 4) -ge $script:__jsonLen) { throw 'Invalid JSON: bad unicode escape' }
                $hexText = $script:__jsonSrc.Substring($script:__jsonIdx + 1, 4)
                for ($hexIdx = 0; $hexIdx -lt 4; $hexIdx++) {
                    $hexCode = [int]$hexText[$hexIdx]
                    $isHex = (($hexCode -ge 48 -and $hexCode -le 57) -or ($hexCode -ge 65 -and $hexCode -le 70) -or ($hexCode -ge 97 -and $hexCode -le 102))
                    if (-not $isHex) { throw 'Invalid JSON: bad unicode escape' }
                }
                $unicodeVal = [Convert]::ToInt32($hexText, 16)
                [void]$builder.Append([char]$unicodeVal)
                $script:__jsonIdx = $script:__jsonIdx + 5
            } else {
                throw 'Invalid JSON: bad escape'
            }
        } else {
            [void]$builder.Append([char]$codePoint)
            $script:__jsonIdx = $script:__jsonIdx + 1
        }
    }
    throw 'Invalid JSON: unterminated string'
}

function Read-JsonNumber {
    $startIndex = $script:__jsonIdx
    if ([int]$script:__jsonSrc[$script:__jsonIdx] -eq 45) {
        $script:__jsonIdx = $script:__jsonIdx + 1
        if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: bad number' }
    }
    $firstCode = [int]$script:__jsonSrc[$script:__jsonIdx]
    if ($firstCode -eq 48) {
        $script:__jsonIdx = $script:__jsonIdx + 1
        if ($script:__jsonIdx -lt $script:__jsonLen) {
            $afterZeroCode = [int]$script:__jsonSrc[$script:__jsonIdx]
            if ($afterZeroCode -ge 48 -and $afterZeroCode -le 57) { throw 'Invalid JSON: leading zero' }
        }
    } elseif ($firstCode -ge 49 -and $firstCode -le 57) {
        $script:__jsonIdx = $script:__jsonIdx + 1
        while ($script:__jsonIdx -lt $script:__jsonLen) {
            $digitCode = [int]$script:__jsonSrc[$script:__jsonIdx]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $script:__jsonIdx = $script:__jsonIdx + 1
            } else {
                break
            }
        }
    } else {
        throw 'Invalid JSON: bad number'
    }
    if ($script:__jsonIdx -lt $script:__jsonLen -and [int]$script:__jsonSrc[$script:__jsonIdx] -eq 46) {
        $script:__jsonIdx = $script:__jsonIdx + 1
        if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: bad fraction' }
        $fracCode = [int]$script:__jsonSrc[$script:__jsonIdx]
        if ($fracCode -lt 48 -or $fracCode -gt 57) { throw 'Invalid JSON: bad fraction' }
        while ($script:__jsonIdx -lt $script:__jsonLen) {
            $fracDigitCode = [int]$script:__jsonSrc[$script:__jsonIdx]
            if ($fracDigitCode -ge 48 -and $fracDigitCode -le 57) {
                $script:__jsonIdx = $script:__jsonIdx + 1
            } else {
                break
            }
        }
    }
    if ($script:__jsonIdx -lt $script:__jsonLen) {
        $expCode = [int]$script:__jsonSrc[$script:__jsonIdx]
        if ($expCode -eq 101 -or $expCode -eq 69) {
            $script:__jsonIdx = $script:__jsonIdx + 1
            if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: bad exponent' }
            $signCode = [int]$script:__jsonSrc[$script:__jsonIdx]
            if ($signCode -eq 43 -or $signCode -eq 45) {
                $script:__jsonIdx = $script:__jsonIdx + 1
                if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: bad exponent' }
            }
            $expDigitCode = [int]$script:__jsonSrc[$script:__jsonIdx]
            if ($expDigitCode -lt 48 -or $expDigitCode -gt 57) { throw 'Invalid JSON: bad exponent' }
            while ($script:__jsonIdx -lt $script:__jsonLen) {
                $expLoopCode = [int]$script:__jsonSrc[$script:__jsonIdx]
                if ($expLoopCode -ge 48 -and $expLoopCode -le 57) {
                    $script:__jsonIdx = $script:__jsonIdx + 1
                } else {
                    break
                }
            }
        }
    }
    $numberText = $script:__jsonSrc.Substring($startIndex, $script:__jsonIdx - $startIndex)
    $numberValue = 0.0
    $parseOk = [double]::TryParse($numberText, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$numberValue)
    if (-not $parseOk) { $numberValue = [double]::NaN }
    return $numberValue
}

function Read-JsonObject {
    $script:__jsonIdx = $script:__jsonIdx + 1
    $dictObj = New-Object -TypeName 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList ([System.StringComparer]::Ordinal)
    Skip-JsonWhitespace
    if ($script:__jsonIdx -lt $script:__jsonLen -and [int]$script:__jsonSrc[$script:__jsonIdx] -eq 125) {
        $script:__jsonIdx = $script:__jsonIdx + 1
        return ,$dictObj
    }
    while ($true) {
        Skip-JsonWhitespace
        if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: unterminated object' }
        if ([int]$script:__jsonSrc[$script:__jsonIdx] -ne 34) { throw 'Invalid JSON: expected key' }
        $keyText = Read-JsonString
        Skip-JsonWhitespace
        if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: missing colon' }
        if ([int]$script:__jsonSrc[$script:__jsonIdx] -ne 58) { throw 'Invalid JSON: missing colon' }
        $script:__jsonIdx = $script:__jsonIdx + 1
        $valItem = Read-JsonValue
        if ($dictObj.ContainsKey($keyText)) { throw 'Invalid JSON: duplicate key' }
        $dictObj.Add($keyText, $valItem)
        Skip-JsonWhitespace
        if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: unterminated object' }
        $closeCode = [int]$script:__jsonSrc[$script:__jsonIdx]
        if ($closeCode -eq 44) {
            $script:__jsonIdx = $script:__jsonIdx + 1
            continue
        }
        if ($closeCode -eq 125) {
            $script:__jsonIdx = $script:__jsonIdx + 1
            return ,$dictObj
        }
        throw 'Invalid JSON: expected comma or closing brace'
    }
}

function Read-JsonArray {
    $script:__jsonIdx = $script:__jsonIdx + 1
    $listObj = New-Object System.Collections.ArrayList
    Skip-JsonWhitespace
    if ($script:__jsonIdx -lt $script:__jsonLen -and [int]$script:__jsonSrc[$script:__jsonIdx] -eq 93) {
        $script:__jsonIdx = $script:__jsonIdx + 1
        return ,$listObj
    }
    while ($true) {
        $itemVal = Read-JsonValue
        [void]$listObj.Add($itemVal)
        Skip-JsonWhitespace
        if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: unterminated array' }
        $sepCode = [int]$script:__jsonSrc[$script:__jsonIdx]
        if ($sepCode -eq 44) {
            $script:__jsonIdx = $script:__jsonIdx + 1
            Skip-JsonWhitespace
            if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: unterminated array' }
            if ([int]$script:__jsonSrc[$script:__jsonIdx] -eq 93) { throw 'Invalid JSON: trailing comma' }
            continue
        }
        if ($sepCode -eq 93) {
            $script:__jsonIdx = $script:__jsonIdx + 1
            return ,$listObj
        }
        throw 'Invalid JSON: expected comma or closing bracket'
    }
}

function Read-JsonValue {
    Skip-JsonWhitespace
    if ($script:__jsonIdx -ge $script:__jsonLen) { throw 'Invalid JSON: unexpected end' }
    $codePoint = [int]$script:__jsonSrc[$script:__jsonIdx]
    if ($codePoint -eq 34) {
        return Read-JsonString
    }
    if ($codePoint -eq 123) {
        $objectResult = Read-JsonObject
        return ,$objectResult
    }
    if ($codePoint -eq 91) {
        $arrayResult = Read-JsonArray
        return ,$arrayResult
    }
    if ($codePoint -eq 116) {
        if (($script:__jsonIdx + 4) -gt $script:__jsonLen) { throw 'Invalid JSON: bad literal' }
        if ([string]::CompareOrdinal($script:__jsonSrc, $script:__jsonIdx, 'true', 0, 4) -ne 0) { throw 'Invalid JSON: bad literal' }
        $script:__jsonIdx = $script:__jsonIdx + 4
        return $true
    }
    if ($codePoint -eq 102) {
        if (($script:__jsonIdx + 5) -gt $script:__jsonLen) { throw 'Invalid JSON: bad literal' }
        if ([string]::CompareOrdinal($script:__jsonSrc, $script:__jsonIdx, 'false', 0, 5) -ne 0) { throw 'Invalid JSON: bad literal' }
        $script:__jsonIdx = $script:__jsonIdx + 5
        return $false
    }
    if ($codePoint -eq 110) {
        if (($script:__jsonIdx + 4) -gt $script:__jsonLen) { throw 'Invalid JSON: bad literal' }
        if ([string]::CompareOrdinal($script:__jsonSrc, $script:__jsonIdx, 'null', 0, 4) -ne 0) { throw 'Invalid JSON: bad literal' }
        $script:__jsonIdx = $script:__jsonIdx + 4
        return $null
    }
    if ($codePoint -eq 45 -or ($codePoint -ge 48 -and $codePoint -le 57)) {
        return Read-JsonNumber
    }
    throw 'Invalid JSON: unexpected character'
}

function Parse-JsonDocument {
    param([string]$TextValue)
    $script:__jsonSrc = $TextValue
    $script:__jsonIdx = 0
    $script:__jsonLen = $TextValue.Length
    $script:__jsonValue = $null
    Skip-JsonWhitespace
    $docVal = Read-JsonValue
    Skip-JsonWhitespace
    if ($script:__jsonIdx -ne $script:__jsonLen) { throw 'Invalid JSON: trailing content' }
    $script:__jsonValue = $docVal
}

function Read-JsonObjectFile {
    param([string]$FilePath)
    $bytes = [System.IO.File]::ReadAllBytes($FilePath)
    $startIndex = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) {
        $startIndex = 3
    }
    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    if ($startIndex -eq 0) {
        $textValue = $utf8Strict.GetString($bytes)
    } else {
        $textValue = $utf8Strict.GetString($bytes, $startIndex, $bytes.Length - $startIndex)
    }
    Parse-JsonDocument $textValue
    $docObj = $script:__jsonValue
    if ($null -eq $docObj -or -not ($docObj -is [System.Collections.Generic.Dictionary[string,object]])) {
        throw 'Invalid JSON: root must be an object'
    }
    return ,$docObj
}

$script:__exitCode = 1
try {
    if ($args.Count -ne 1) { throw 'Expected exactly one argument: ROOT' }
    $rootArgText = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgText)) { throw 'ROOT is empty' }
    $rootFullPath = [System.IO.Path]::GetFullPath($rootArgText)
    if (-not [System.IO.Directory]::Exists($rootFullPath)) { throw 'ROOT is not an existing directory' }

    $requestPath = [System.IO.Path]::Combine($rootFullPath, 'request.json')
    if (-not [System.IO.File]::Exists($requestPath)) { throw 'request.json is not a regular file' }
    $requestObj = Read-JsonObjectFile $requestPath
    if (-not $requestObj.ContainsKey('send')) { throw 'request.json missing send' }
    $sendValue = $requestObj['send']
    if (-not ($sendValue -is [System.Boolean])) { throw 'request.json send must be boolean' }

    if (-not $sendValue) {
        $script:__exitCode = 0
    } else {
        if (-not $requestObj.ContainsKey('lane')) { throw 'request.json missing lane' }
        $laneValue = $requestObj['lane']
        if (-not ($laneValue -is [System.String])) { throw 'request.json lane must be string' }
        $isFast = [string]::Equals($laneValue, 'fast', [System.StringComparison]::Ordinal)
        $isSlow = [string]::Equals($laneValue, 'slow', [System.StringComparison]::Ordinal)
        if (-not ($isFast -or $isSlow)) { throw 'request.json lane must be fast or slow' }

        if ($isFast) {
            $approvalPath = [System.IO.Path]::Combine($rootFullPath, 'approval.json')
            if (-not [System.IO.File]::Exists($approvalPath)) { throw 'approval.json is not a regular file' }
            $approvalObj = Read-JsonObjectFile $approvalPath
            if (-not $approvalObj.ContainsKey('approved')) { throw 'approval.json missing approved' }
            $approvedValue = $approvalObj['approved']
            if (-not ($approvedValue -is [System.Boolean])) { throw 'approval.json approved must be boolean' }
            if (-not $approvedValue) { throw 'approval.json approved must be true' }
        }

        $selectedDirPath = [System.IO.Path]::Combine($rootFullPath, $laneValue)
        if (-not [System.IO.Directory]::Exists($selectedDirPath)) { throw 'selected directory does not exist' }

        $infoPath = [System.IO.Path]::Combine($selectedDirPath, 'info.json')
        if (-not [System.IO.File]::Exists($infoPath)) { throw 'info.json is not a regular file' }
        $infoObj = Read-JsonObjectFile $infoPath
        if (-not $infoObj.ContainsKey('ready')) { throw 'info.json missing ready' }
        $readyValue = $infoObj['ready']
        if (-not ($readyValue -is [System.Boolean])) { throw 'info.json ready must be boolean' }
        if (-not $readyValue) { throw 'info.json ready must be true' }

        $sourcePayload = [System.IO.Path]::Combine($selectedDirPath, 'payload.bin')
        $sourceReceipt = [System.IO.Path]::Combine($selectedDirPath, 'receipt.txt')
        if (-not [System.IO.File]::Exists($sourcePayload)) { throw 'payload.bin is not a regular file' }
        if (-not [System.IO.File]::Exists($sourceReceipt)) { throw 'receipt.txt is not a regular file' }

        $outDirPath = [System.IO.Path]::Combine($rootFullPath, 'out')
        if (-not [System.IO.Directory]::Exists($outDirPath)) { throw 'out directory does not exist' }

        $destPayload = [System.IO.Path]::Combine($outDirPath, 'payload.bin')
        $destReceipt = [System.IO.Path]::Combine($outDirPath, 'receipt.txt')
        if ([System.IO.File]::Exists($destPayload) -or [System.IO.Directory]::Exists($destPayload)) { throw 'destination payload.bin already exists' }
        if ([System.IO.File]::Exists($destReceipt) -or [System.IO.Directory]::Exists($destReceipt)) { throw 'destination receipt.txt already exists' }

        [System.IO.File]::Copy($sourcePayload, $destPayload, $false)
        [System.IO.File]::Copy($sourceReceipt, $destReceipt, $false)
        $script:__exitCode = 0
    }
} catch {
    $script:__exitCode = 1
    try {
        $errMessage = $_.Exception.Message
        [Console]::Error.WriteLine($errMessage)
    } catch {
    }
}
exit $script:__exitCode
