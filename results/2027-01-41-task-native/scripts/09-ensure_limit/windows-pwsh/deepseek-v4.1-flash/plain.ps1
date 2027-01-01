$ErrorActionPreference = 'Stop'

function Stop-InvalidInput {
    param([string]$Message)
    throw (New-Object System.Exception($Message))
}

function Skip-JsonWhitespace {
    $txt = $script:JText
    $len = $script:JLength
    $pos = $script:JPos
    while ($pos -lt $len) {
        $code = [int]$txt[$pos]
        if ($code -eq 32 -or $code -eq 9 -or $code -eq 10 -or $code -eq 13) {
            $pos++
        } else {
            break
        }
    }
    $script:JPos = $pos
}

function Read-JsonString {
    param([bool]$Decode)
    $txt = $script:JText
    $len = $script:JLength
    $pos = $script:JPos
    if ($pos -ge $len -or $txt[$pos] -ne '"') {
        Stop-InvalidInput 'Expected JSON string'
    }
    $pos++
    $builder = $null
    if ($Decode) {
        $builder = New-Object System.Text.StringBuilder
    }
    while ($pos -lt $len) {
        $ch = $txt[$pos]
        $code = [int]$ch
        if ($ch -eq '"') {
            $pos++
            $script:JPos = $pos
            if ($Decode) {
                return $builder.ToString()
            }
            return $null
        }
        if ($code -lt 32) {
            Stop-InvalidInput 'Control character in JSON string'
        }
        if ($ch -eq '\') {
            $pos++
            if ($pos -ge $len) {
                Stop-InvalidInput 'Unterminated JSON escape'
            }
            $esc = $txt[$pos]
            $pos++
            if ($esc -eq '"' -or $esc -eq '\' -or $esc -eq '/') {
                if ($Decode) {
                    [void]$builder.Append($esc)
                }
            } elseif ($esc -eq 'b') {
                if ($Decode) {
                    [void]$builder.Append([char]8)
                }
            } elseif ($esc -eq 'f') {
                if ($Decode) {
                    [void]$builder.Append([char]12)
                }
            } elseif ($esc -eq 'n') {
                if ($Decode) {
                    [void]$builder.Append([char]10)
                }
            } elseif ($esc -eq 'r') {
                if ($Decode) {
                    [void]$builder.Append([char]13)
                }
            } elseif ($esc -eq 't') {
                if ($Decode) {
                    [void]$builder.Append([char]9)
                }
            } elseif ($esc -eq 'u') {
                if ($pos + 4 -gt $len) {
                    Stop-InvalidInput 'Incomplete Unicode escape'
                }
                $hexValue = 0
                $hexIndex = 0
                while ($hexIndex -lt 4) {
                    $hc = [int]$txt[$pos + $hexIndex]
                    if ($hc -ge 48 -and $hc -le 57) {
                        $digitValue = $hc - 48
                    } elseif ($hc -ge 65 -and $hc -le 70) {
                        $digitValue = $hc - 55
                    } elseif ($hc -ge 97 -and $hc -le 102) {
                        $digitValue = $hc - 87
                    } else {
                        Stop-InvalidInput 'Invalid Unicode escape'
                    }
                    $hexValue = ($hexValue * 16) + $digitValue
                    $hexIndex++
                }
                if ($Decode) {
                    [void]$builder.Append([char]$hexValue)
                }
                $pos += 4
            } else {
                Stop-InvalidInput 'Invalid JSON escape'
            }
        } else {
            if ($Decode) {
                [void]$builder.Append($ch)
            }
            $pos++
        }
    }
    Stop-InvalidInput 'Unterminated JSON string'
}

function Parse-JsonNumber {
    $txt = $script:JText
    $len = $script:JLength
    $start = $script:JPos
    $pos = $start
    if ($pos -ge $len) {
        Stop-InvalidInput 'Expected JSON number'
    }
    $code = [int]$txt[$pos]
    if ($code -eq 45) {
        $pos++
        if ($pos -ge $len) {
            Stop-InvalidInput 'Invalid JSON number'
        }
        $code = [int]$txt[$pos]
    }
    if ($code -eq 48) {
        $pos++
    } elseif ($code -ge 49 -and $code -le 57) {
        $pos++
        while ($pos -lt $len) {
            $digitCode = [int]$txt[$pos]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $pos++
            } else {
                break
            }
        }
    } else {
        Stop-InvalidInput 'Invalid JSON number'
    }
    $isInteger = $true
    if ($pos -lt $len -and [int]$txt[$pos] -eq 46) {
        $isInteger = $false
        $pos++
        if ($pos -ge $len) {
            Stop-InvalidInput 'Invalid JSON fraction'
        }
        $digitCode = [int]$txt[$pos]
        if ($digitCode -lt 48 -or $digitCode -gt 57) {
            Stop-InvalidInput 'Invalid JSON fraction'
        }
        while ($pos -lt $len) {
            $digitCode = [int]$txt[$pos]
            if ($digitCode -ge 48 -and $digitCode -le 57) {
                $pos++
            } else {
                break
            }
        }
    }
    if ($pos -lt $len) {
        $expCode = [int]$txt[$pos]
        if ($expCode -eq 101 -or $expCode -eq 69) {
            $isInteger = $false
            $pos++
            if ($pos -lt $len) {
                $signCode = [int]$txt[$pos]
                if ($signCode -eq 43 -or $signCode -eq 45) {
                    $pos++
                }
            }
            if ($pos -ge $len) {
                Stop-InvalidInput 'Invalid JSON exponent'
            }
            $digitCode = [int]$txt[$pos]
            if ($digitCode -lt 48 -or $digitCode -gt 57) {
                Stop-InvalidInput 'Invalid JSON exponent'
            }
            while ($pos -lt $len) {
                $digitCode = [int]$txt[$pos]
                if ($digitCode -ge 48 -and $digitCode -le 57) {
                    $pos++
                } else {
                    break
                }
            }
        }
    }
    $script:JPos = $pos
    $lexeme = $txt.Substring($start, $pos - $start)
    return [pscustomobject]@{
        Start = $start
        End = $pos
        IsInteger = $isInteger
        Lexeme = $lexeme
    }
}

function Expect-JsonLiteral {
    param([string]$LiteralText)
    $litLen = $LiteralText.Length
    if ($script:JPos + $litLen -gt $script:JLength) {
        Stop-InvalidInput 'Invalid JSON literal'
    }
    if ($script:JText.Substring($script:JPos, $litLen) -cne $LiteralText) {
        Stop-InvalidInput 'Invalid JSON literal'
    }
    $script:JPos += $litLen
}

function Parse-JsonArray {
    $script:JPos++
    Skip-JsonWhitespace
    if ($script:JPos -lt $script:JLength -and $script:JText[$script:JPos] -eq ']') {
        $script:JPos++
        return
    }
    while ($true) {
        Parse-JsonValue 0
        Skip-JsonWhitespace
        if ($script:JPos -ge $script:JLength) {
            Stop-InvalidInput 'Unterminated JSON array'
        }
        $code = [int]$script:JText[$script:JPos]
        if ($code -eq 44) {
            $script:JPos++
            continue
        }
        if ($code -eq 93) {
            $script:JPos++
            return
        }
        Stop-InvalidInput 'Invalid JSON array separator'
    }
}

function Parse-JsonObject {
    param([int]$Role)
    $script:JPos++
    Skip-JsonWhitespace
    if ($script:JPos -lt $script:JLength -and $script:JText[$script:JPos] -eq '}') {
        $script:JPos++
        return
    }
    $seenKeys = New-Object 'System.Collections.Generic.HashSet[string]'
    while ($true) {
        Skip-JsonWhitespace
        if ($script:JPos -ge $script:JLength -or $script:JText[$script:JPos] -ne '"') {
            Stop-InvalidInput 'Expected JSON object key'
        }
        $keyText = Read-JsonString $true
        if (-not $seenKeys.Add($keyText)) {
            Stop-InvalidInput 'Duplicate JSON object key'
        }
        Skip-JsonWhitespace
        if ($script:JPos -ge $script:JLength -or $script:JText[$script:JPos] -ne ':') {
            Stop-InvalidInput 'Expected JSON colon'
        }
        $script:JPos++
        if ($Role -eq 1 -and $keyText -ceq 'limits') {
            $script:HasLimits = $true
            Parse-JsonValue 2
        } elseif ($Role -eq 2 -and $keyText -ceq 'workers') {
            $script:HasWorkers = $true
            Parse-JsonValue 3
        } else {
            Parse-JsonValue 0
        }
        Skip-JsonWhitespace
        if ($script:JPos -ge $script:JLength) {
            Stop-InvalidInput 'Unterminated JSON object'
        }
        $code = [int]$script:JText[$script:JPos]
        if ($code -eq 44) {
            $script:JPos++
            continue
        }
        if ($code -eq 125) {
            $script:JPos++
            return
        }
        Stop-InvalidInput 'Invalid JSON object separator'
    }
}

function Parse-JsonValue {
    param([int]$Role)
    Skip-JsonWhitespace
    if ($script:JPos -ge $script:JLength) {
        Stop-InvalidInput 'Unexpected end of JSON'
    }
    $code = [int]$script:JText[$script:JPos]
    if ($Role -eq 1 -or $Role -eq 2) {
        if ($code -ne 123) {
            Stop-InvalidInput 'Expected JSON object'
        }
        Parse-JsonObject $Role
        return
    }
    if ($Role -eq 3) {
        if ($code -eq 45 -or ($code -ge 48 -and $code -le 57)) {
            $numberInfo = Parse-JsonNumber
            $script:WorkerFound = $true
            $script:WorkerStart = [int]$numberInfo.Start
            $script:WorkerEnd = [int]$numberInfo.End
            $script:WorkerInteger = [bool]$numberInfo.IsInteger
            $script:WorkerLexeme = [string]$numberInfo.Lexeme
            return
        }
        Stop-InvalidInput 'workers is not a JSON integer'
    }
    if ($code -eq 123) {
        Parse-JsonObject 0
        return
    }
    if ($code -eq 91) {
        Parse-JsonArray
        return
    }
    if ($code -eq 34) {
        $null = Read-JsonString $false
        return
    }
    if ($code -eq 45 -or ($code -ge 48 -and $code -le 57)) {
        $null = Parse-JsonNumber
        return
    }
    if ($code -eq 116) {
        Expect-JsonLiteral 'true'
        return
    }
    if ($code -eq 102) {
        Expect-JsonLiteral 'false'
        return
    }
    if ($code -eq 110) {
        Expect-JsonLiteral 'null'
        return
    }
    Stop-InvalidInput 'Invalid JSON value'
}

try {
    if ($args.Count -ne 1) {
        Stop-InvalidInput 'Expected one argument'
    }
    $rootInput = [string]$args[0]
    if ($rootInput.Length -eq 0) {
        Stop-InvalidInput 'Empty root path'
    }
    $baseDirectory = $PWD.ProviderPath
    if ([System.IO.Path]::IsPathRooted($rootInput)) {
        $rootFullPath = [System.IO.Path]::GetFullPath($rootInput)
    } else {
        $combinedPath = [System.IO.Path]::Combine($baseDirectory, $rootInput)
        $rootFullPath = [System.IO.Path]::GetFullPath($combinedPath)
    }
    if (-not [System.IO.Directory]::Exists($rootFullPath)) {
        Stop-InvalidInput 'Root directory does not exist'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootFullPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Stop-InvalidInput 'Root is a link'
    }
    $engineFilePath = [System.IO.Path]::Combine($rootFullPath, 'engine.json')
    if (-not [System.IO.File]::Exists($engineFilePath)) {
        Stop-InvalidInput 'engine.json does not exist'
    }
    $engineAttributes = [System.IO.File]::GetAttributes($engineFilePath)
    if (($engineAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        Stop-InvalidInput 'engine.json is not a regular file'
    }
    if (($engineAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Stop-InvalidInput 'engine.json is a link'
    }

    $rawBytes = [System.IO.File]::ReadAllBytes($engineFilePath)
    $hasBom = $false
    $startOffset = 0
    if ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF) {
        $hasBom = $true
        $startOffset = 3
    }
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    if ($rawBytes.Length -gt $startOffset) {
        $jsonText = $strictUtf8.GetString($rawBytes, $startOffset, $rawBytes.Length - $startOffset)
    } else {
        $jsonText = ''
    }

    $script:JText = $jsonText
    $script:JLength = $jsonText.Length
    $script:JPos = 0
    $script:HasLimits = $false
    $script:HasWorkers = $false
    $script:WorkerFound = $false
    $script:WorkerInteger = $false
    $script:WorkerStart = -1
    $script:WorkerEnd = -1
    $script:WorkerLexeme = ''

    Parse-JsonValue 1
    Skip-JsonWhitespace
    if ($script:JPos -ne $script:JLength) {
        Stop-InvalidInput 'Trailing data after JSON'
    }
    if (-not $script:HasLimits) {
        Stop-InvalidInput 'Missing limits'
    }
    if (-not $script:HasWorkers) {
        Stop-InvalidInput 'Missing limits.workers'
    }
    if (-not $script:WorkerFound) {
        Stop-InvalidInput 'Missing limits.workers'
    }
    if (-not $script:WorkerInteger) {
        Stop-InvalidInput 'limits.workers is not a JSON integer'
    }

    if ($script:WorkerLexeme -cne '12') {
        $updatedText = $script:JText.Substring(0, $script:WorkerStart) + '12' + $script:JText.Substring($script:WorkerEnd)
        $updatedBody = $strictUtf8.GetBytes($updatedText)
        if ($hasBom) {
            $updatedBytes = New-Object byte[] ($updatedBody.Length + 3)
            $updatedBytes[0] = [byte]0xEF
            $updatedBytes[1] = [byte]0xBB
            $updatedBytes[2] = [byte]0xBF
            [System.Array]::Copy($updatedBody, 0, $updatedBytes, 3, $updatedBody.Length)
        } else {
            $updatedBytes = $updatedBody
        }
        [System.IO.File]::WriteAllBytes($engineFilePath, $updatedBytes)
    }
} catch {
    exit 1
}

exit 0
