# Standalone Windows PowerShell 5.1 script.
# Enable delivery.alerts.enabled in ROOT\monitor.toml, preserving all other bytes.

$script:TomlText = ''
$script:TomlLen = 0
$script:TomlPos = 0

$script:RxDecInt = [System.Text.RegularExpressions.Regex]::new('\A[+-]?(?:0|[1-9](?:_?[0-9])*)\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
$script:RxHexInt = [System.Text.RegularExpressions.Regex]::new('\A0x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
$script:RxOctInt = [System.Text.RegularExpressions.Regex]::new('\A0o[0-7](?:_?[0-7])*\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
$script:RxBinInt = [System.Text.RegularExpressions.Regex]::new('\A0b[01](?:_?[01])*\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
$script:RxFloatSpecial = [System.Text.RegularExpressions.Regex]::new('\A[+-]?(?:inf|nan)\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
$script:RxFloat = [System.Text.RegularExpressions.Regex]::new('\A[+-]?(?:0|[1-9](?:_?[0-9])*)(?:(?:\.[0-9](?:_?[0-9])*)(?:[eE][+-]?[0-9](?:_?[0-9])*)?|(?:[eE][+-]?[0-9](?:_?[0-9])*))\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)

function New-TomlTable {
    param([string]$Origin)
    $children = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    return [pscustomobject]@{
        Kind = 'Table'
        Origin = $Origin
        Children = $children
        Elements = $null
        BoolValue = $false
        Start = -1
        End = -1
    }
}

function New-TomlScalarNode {
    param([string]$Kind, [int]$StartPos, [int]$EndPos)
    return [pscustomobject]@{
        Kind = $Kind
        Origin = 'Scalar'
        Children = $null
        Elements = $null
        BoolValue = $false
        Start = $StartPos
        End = $EndPos
    }
}

function New-TomlBoolNode {
    param([bool]$Value, [int]$StartPos, [int]$EndPos)
    return [pscustomobject]@{
        Kind = 'Bool'
        Origin = 'Scalar'
        Children = $null
        Elements = $null
        BoolValue = $Value
        Start = $StartPos
        End = $EndPos
    }
}

function Get-TomlCodeAt {
    param([int]$Index)
    if ($Index -lt 0 -or $Index -ge $script:TomlLen) {
        return -1
    }
    return [int][char]$script:TomlText[$Index]
}

function Skip-TomlSpaces {
    while ($script:TomlPos -lt $script:TomlLen) {
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        if ($cp -eq 32 -or $cp -eq 9) {
            $script:TomlPos++
        } else {
            break
        }
    }
}

function Read-TomlComment {
    # Current position is at '#'.
    $script:TomlPos++
    while ($script:TomlPos -lt $script:TomlLen) {
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        if ($cp -eq 10 -or $cp -eq 13) {
            break
        }
        if ($cp -lt 32) {
            if ($cp -ne 9) {
                throw 'invalid control character in comment'
            }
        } elseif ($cp -eq 127) {
            throw 'invalid control character in comment'
        }
        $script:TomlPos++
    }
}

function Consume-TomlLineEnding {
    if ($script:TomlPos -ge $script:TomlLen) {
        return $false
    }
    $cp = [int][char]$script:TomlText[$script:TomlPos]
    if ($cp -eq 10) {
        $script:TomlPos++
        return $true
    }
    if ($cp -eq 13) {
        if ($script:TomlPos + 1 -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos + 1]) -eq 10) {
            $script:TomlPos += 2
            return $true
        }
        throw 'bare carriage return'
    }
    return $false
}

function Skip-TomlArrayWs {
    while ($true) {
        Skip-TomlSpaces
        if ($script:TomlPos -ge $script:TomlLen) {
            return
        }
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        if ($cp -eq 10) {
            $script:TomlPos++
            continue
        }
        if ($cp -eq 13) {
            [void](Consume-TomlLineEnding)
            continue
        }
        if ($cp -eq 35) {
            Read-TomlComment
            continue
        }
        return
    }
}

function Read-TomlHexDigits {
    param([int]$Count)
    if ($script:TomlPos + $Count -gt $script:TomlLen) {
        throw 'short unicode escape'
    }
    $value = [long]0
    for ($idx = 0; $idx -lt $Count; $idx++) {
        $cp = [int][char]$script:TomlText[$script:TomlPos + $idx]
        $digit = -1
        if ($cp -ge 48 -and $cp -le 57) {
            $digit = $cp - 48
        } elseif ($cp -ge 65 -and $cp -le 70) {
            $digit = $cp - 55
        } elseif ($cp -ge 97 -and $cp -le 102) {
            $digit = $cp - 87
        } else {
            throw 'invalid unicode escape digit'
        }
        $value = $value * 16 + $digit
    }
    $script:TomlPos += $Count
    return $value
}

function Read-TomlEscapeSequence {
    # Current position is at the backslash.
    $script:TomlPos++
    if ($script:TomlPos -ge $script:TomlLen) {
        throw 'unterminated escape sequence'
    }
    $cp = [int][char]$script:TomlText[$script:TomlPos]
    if ($cp -eq 98) {
        $script:TomlPos++
        return [string][char]8
    }
    if ($cp -eq 116) {
        $script:TomlPos++
        return [string][char]9
    }
    if ($cp -eq 110) {
        $script:TomlPos++
        return [string][char]10
    }
    if ($cp -eq 102) {
        $script:TomlPos++
        return [string][char]12
    }
    if ($cp -eq 114) {
        $script:TomlPos++
        return [string][char]13
    }
    if ($cp -eq 34) {
        $script:TomlPos++
        return '"'
    }
    if ($cp -eq 92) {
        $script:TomlPos++
        return '\'
    }
    if ($cp -eq 117 -or $cp -eq 85) {
        $script:TomlPos++
        $count = 4
        if ($cp -eq 85) {
            $count = 8
        }
        $scalar = Read-TomlHexDigits $count
        if ($scalar -lt 0 -or $scalar -gt 0x10FFFF -or ($scalar -ge 0xD800 -and $scalar -le 0xDFFF)) {
            throw 'invalid unicode scalar value'
        }
        return [char]::ConvertFromUtf32([int]$scalar)
    }
    throw 'invalid escape sequence'
}

function Read-TomlBasicStringSingle {
    # Current position is at the opening double quote.
    $script:TomlPos++
    $builder = [System.Text.StringBuilder]::new()
    while ($true) {
        if ($script:TomlPos -ge $script:TomlLen) {
            throw 'unterminated basic string'
        }
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        if ($cp -eq 34) {
            $script:TomlPos++
            return $builder.ToString()
        }
        if ($cp -eq 92) {
            $escaped = Read-TomlEscapeSequence
            [void]$builder.Append($escaped)
            continue
        }
        if ($cp -eq 10 -or $cp -eq 13) {
            throw 'newline in single-line basic string'
        }
        if ($cp -eq 9 -or ($cp -ge 32 -and $cp -le 126) -or $cp -ge 128) {
            [void]$builder.Append([char]$cp)
            $script:TomlPos++
            continue
        }
        throw 'invalid character in basic string'
    }
}

function Read-TomlBasicStringMulti {
    # Current position is at the first of three opening double quotes.
    $script:TomlPos += 3
    $builder = [System.Text.StringBuilder]::new()

    if ($script:TomlPos -lt $script:TomlLen) {
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        if ($cp -eq 10) {
            $script:TomlPos++
        } elseif ($cp -eq 13) {
            if ($script:TomlPos + 1 -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos + 1]) -eq 10) {
                $script:TomlPos += 2
            } else {
                throw 'bare carriage return'
            }
        }
    }

    while ($true) {
        if ($script:TomlPos -ge $script:TomlLen) {
            throw 'unterminated multiline basic string'
        }
        $cp = [int][char]$script:TomlText[$script:TomlPos]

        if ($cp -eq 92) {
            $scan = $script:TomlPos + 1
            while ($scan -lt $script:TomlLen) {
                $sc = [int][char]$script:TomlText[$scan]
                if ($sc -eq 32 -or $sc -eq 9) {
                    $scan++
                } else {
                    break
                }
            }
            if ($scan -lt $script:TomlLen) {
                $sc = [int][char]$script:TomlText[$scan]
                if ($sc -eq 10 -or $sc -eq 13) {
                    if ($sc -eq 13) {
                        if ($scan + 1 -ge $script:TomlLen -or ([int][char]$script:TomlText[$scan + 1]) -ne 10) {
                            throw 'bare carriage return'
                        }
                        $script:TomlPos = $scan + 2
                    } else {
                        $script:TomlPos = $scan + 1
                    }
                    while ($script:TomlPos -lt $script:TomlLen) {
                        $wc = [int][char]$script:TomlText[$script:TomlPos]
                        if ($wc -eq 32 -or $wc -eq 9 -or $wc -eq 10) {
                            $script:TomlPos++
                            continue
                        }
                        if ($wc -eq 13) {
                            if ($script:TomlPos + 1 -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos + 1]) -eq 10) {
                                $script:TomlPos += 2
                                continue
                            }
                            throw 'bare carriage return'
                        }
                        break
                    }
                    continue
                }
            }
            $escaped = Read-TomlEscapeSequence
            [void]$builder.Append($escaped)
            continue
        }

        if ($cp -eq 34) {
            $runStart = $script:TomlPos
            $run = 0
            while (($runStart + $run) -lt $script:TomlLen -and ([int][char]$script:TomlText[$runStart + $run]) -eq 34) {
                $run++
            }
            if ($run -ge 3) {
                if ($run -gt 5) {
                    throw 'too many consecutive quotes'
                }
                $extra = $run - 3
                if ($extra -eq 1) {
                    [void]$builder.Append('"')
                } elseif ($extra -eq 2) {
                    [void]$builder.Append('""')
                }
                $script:TomlPos += $run
                return $builder.ToString()
            }
            for ($q = 0; $q -lt $run; $q++) {
                [void]$builder.Append('"')
            }
            $script:TomlPos += $run
            continue
        }

        if ($cp -eq 10) {
            [void]$builder.Append([char]10)
            $script:TomlPos++
            continue
        }
        if ($cp -eq 13) {
            if ($script:TomlPos + 1 -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos + 1]) -eq 10) {
                [void]$builder.Append([char]10)
                $script:TomlPos += 2
                continue
            }
            throw 'bare carriage return'
        }
        if ($cp -eq 9 -or ($cp -ge 32 -and $cp -le 126) -or $cp -ge 128) {
            [void]$builder.Append([char]$cp)
            $script:TomlPos++
            continue
        }
        throw 'invalid character in multiline basic string'
    }
}

function Read-TomlLiteralStringSingle {
    # Current position is at the opening single quote.
    $script:TomlPos++
    $builder = [System.Text.StringBuilder]::new()
    while ($true) {
        if ($script:TomlPos -ge $script:TomlLen) {
            throw 'unterminated literal string'
        }
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        if ($cp -eq 39) {
            $script:TomlPos++
            return $builder.ToString()
        }
        if ($cp -eq 10 -or $cp -eq 13) {
            throw 'newline in single-line literal string'
        }
        if ($cp -eq 9 -or ($cp -ge 32 -and $cp -le 126) -or $cp -ge 128) {
            [void]$builder.Append([char]$cp)
            $script:TomlPos++
            continue
        }
        throw 'invalid character in literal string'
    }
}

function Read-TomlLiteralStringMulti {
    # Current position is at the first of three opening single quotes.
    $script:TomlPos += 3
    $builder = [System.Text.StringBuilder]::new()

    if ($script:TomlPos -lt $script:TomlLen) {
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        if ($cp -eq 10) {
            $script:TomlPos++
        } elseif ($cp -eq 13) {
            if ($script:TomlPos + 1 -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos + 1]) -eq 10) {
                $script:TomlPos += 2
            } else {
                throw 'bare carriage return'
            }
        }
    }

    while ($true) {
        if ($script:TomlPos -ge $script:TomlLen) {
            throw 'unterminated multiline literal string'
        }
        $cp = [int][char]$script:TomlText[$script:TomlPos]

        if ($cp -eq 39) {
            $runStart = $script:TomlPos
            $run = 0
            while (($runStart + $run) -lt $script:TomlLen -and ([int][char]$script:TomlText[$runStart + $run]) -eq 39) {
                $run++
            }
            if ($run -ge 3) {
                if ($run -gt 5) {
                    throw 'too many consecutive quotes'
                }
                $extra = $run - 3
                if ($extra -eq 1) {
                    [void]$builder.Append("'")
                } elseif ($extra -eq 2) {
                    [void]$builder.Append("''")
                }
                $script:TomlPos += $run
                return $builder.ToString()
            }
            for ($q = 0; $q -lt $run; $q++) {
                [void]$builder.Append("'")
            }
            $script:TomlPos += $run
            continue
        }

        if ($cp -eq 10) {
            [void]$builder.Append([char]10)
            $script:TomlPos++
            continue
        }
        if ($cp -eq 13) {
            if ($script:TomlPos + 1 -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos + 1]) -eq 10) {
                [void]$builder.Append([char]10)
                $script:TomlPos += 2
                continue
            }
            throw 'bare carriage return'
        }
        if ($cp -eq 9 -or ($cp -ge 32 -and $cp -le 126) -or $cp -ge 128) {
            [void]$builder.Append([char]$cp)
            $script:TomlPos++
            continue
        }
        throw 'invalid character in multiline literal string'
    }
}

function Read-TomlSimpleKey {
    if ($script:TomlPos -ge $script:TomlLen) {
        throw 'expected key'
    }
    $cp = [int][char]$script:TomlText[$script:TomlPos]
    if ($cp -eq 34) {
        return Read-TomlBasicStringSingle
    }
    if ($cp -eq 39) {
        return Read-TomlLiteralStringSingle
    }

    $builder = [System.Text.StringBuilder]::new()
    while ($script:TomlPos -lt $script:TomlLen) {
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        $allowed = (($cp -ge 48 -and $cp -le 57) -or ($cp -ge 65 -and $cp -le 90) -or ($cp -ge 97 -and $cp -le 122) -or $cp -eq 95 -or $cp -eq 45)
        if (-not $allowed) {
            break
        }
        [void]$builder.Append([char]$cp)
        $script:TomlPos++
    }
    if ($builder.Length -eq 0) {
        throw 'empty bare key'
    }
    return $builder.ToString()
}

function Read-TomlKey {
    $segments = [System.Collections.Generic.List[string]]::new()
    while ($true) {
        $segment = Read-TomlSimpleKey
        if ($null -eq $segment) {
            $segment = ''
        }
        [void]$segments.Add([string]$segment)
        Skip-TomlSpaces
        if ($script:TomlPos -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos]) -eq 46) {
            $script:TomlPos++
            Skip-TomlSpaces
            continue
        }
        break
    }
    return [pscustomobject]@{ Segments = $segments }
}

function Test-TomlDatePrefixAt {
    param([int]$Index)
    if ($Index + 10 -gt $script:TomlLen) {
        return $false
    }
    for ($j = 0; $j -le 3; $j++) {
        $cp = [int][char]$script:TomlText[$Index + $j]
        if ($cp -lt 48 -or $cp -gt 57) {
            return $false
        }
    }
    if (([int][char]$script:TomlText[$Index + 4]) -ne 45) {
        return $false
    }
    for ($j = 5; $j -le 6; $j++) {
        $cp = [int][char]$script:TomlText[$Index + $j]
        if ($cp -lt 48 -or $cp -gt 57) {
            return $false
        }
    }
    if (([int][char]$script:TomlText[$Index + 7]) -ne 45) {
        return $false
    }
    for ($j = 8; $j -le 9; $j++) {
        $cp = [int][char]$script:TomlText[$Index + $j]
        if ($cp -lt 48 -or $cp -gt 57) {
            return $false
        }
    }
    return $true
}

function Test-TomlTimePrefixAt {
    param([int]$Index)
    if ($Index + 8 -gt $script:TomlLen) {
        return $false
    }
    $layout = @(1, 1, 0, 1, 1, 0, 1, 1)
    for ($j = 0; $j -lt 8; $j++) {
        $cp = [int][char]$script:TomlText[$Index + $j]
        if ($layout[$j] -eq 1) {
            if ($cp -lt 48 -or $cp -gt 57) {
                return $false
            }
        } else {
            if ($cp -ne 58) {
                return $false
            }
        }
    }
    return $true
}

function Read-TomlTimePart {
    param([bool]$AllowOffset)

    if (-not (Test-TomlTimePrefixAt $script:TomlPos)) {
        throw 'invalid time'
    }
    $hour = [int]$script:TomlText.Substring($script:TomlPos, 2)
    $minute = [int]$script:TomlText.Substring($script:TomlPos + 3, 2)
    $second = [int]$script:TomlText.Substring($script:TomlPos + 6, 2)
    if ($hour -gt 23 -or $minute -gt 59 -or $second -gt 59) {
        throw 'time component out of range'
    }
    $script:TomlPos += 8

    if ($script:TomlPos -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos]) -eq 46) {
        $script:TomlPos++
        $fractionDigits = 0
        while ($script:TomlPos -lt $script:TomlLen) {
            $cp = [int][char]$script:TomlText[$script:TomlPos]
            if ($cp -ge 48 -and $cp -le 57) {
                $script:TomlPos++
                $fractionDigits++
            } else {
                break
            }
        }
        if ($fractionDigits -lt 1) {
            throw 'empty fractional seconds'
        }
    }

    $hasOffset = $false
    if ($AllowOffset -and $script:TomlPos -lt $script:TomlLen) {
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        if ($cp -eq 90 -or $cp -eq 122) {
            $script:TomlPos++
            $hasOffset = $true
        } elseif ($cp -eq 43 -or $cp -eq 45) {
            $script:TomlPos++
            if ($script:TomlPos + 5 -gt $script:TomlLen) {
                throw 'short timezone offset'
            }
            $d0 = [int][char]$script:TomlText[$script:TomlPos]
            $d1 = [int][char]$script:TomlText[$script:TomlPos + 1]
            $sep = [int][char]$script:TomlText[$script:TomlPos + 2]
            $d2 = [int][char]$script:TomlText[$script:TomlPos + 3]
            $d3 = [int][char]$script:TomlText[$script:TomlPos + 4]
            if ($d0 -lt 48 -or $d0 -gt 57 -or $d1 -lt 48 -or $d1 -gt 57 -or $sep -ne 58 -or $d2 -lt 48 -or $d2 -gt 57 -or $d3 -lt 48 -or $d3 -gt 57) {
                throw 'invalid timezone offset'
            }
            $offHour = ($d0 - 48) * 10 + ($d1 - 48)
            $offMinute = ($d2 - 48) * 10 + ($d3 - 48)
            if ($offHour -gt 23 -or $offMinute -gt 59) {
                throw 'timezone offset out of range'
            }
            $script:TomlPos += 5
            $hasOffset = $true
        }
    }
    return $hasOffset
}

function Read-TomlDateTimeValue {
    $startPos = $script:TomlPos
    $year = [int]$script:TomlText.Substring($startPos, 4)
    $month = [int]$script:TomlText.Substring($startPos + 5, 2)
    $day = [int]$script:TomlText.Substring($startPos + 8, 2)
    if ($month -lt 1 -or $month -gt 12) {
        throw 'month out of range'
    }
    $daysInMonth = @(31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)
    $maxDay = $daysInMonth[$month - 1]
    if ($month -eq 2) {
        $leap = (($year % 4) -eq 0 -and (($year % 100) -ne 0 -or ($year % 400) -eq 0))
        if ($leap) {
            $maxDay = 29
        }
    }
    if ($day -lt 1 -or $day -gt $maxDay) {
        throw 'day out of range'
    }
    $script:TomlPos = $startPos + 10

    $hasTime = $false
    $hasOffset = $false
    if ($script:TomlPos -lt $script:TomlLen) {
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        if ($cp -eq 84 -or $cp -eq 116) {
            $script:TomlPos++
            $hasOffset = Read-TomlTimePart $true
            $hasTime = $true
        } elseif ($cp -eq 32) {
            if (Test-TomlTimePrefixAt ($script:TomlPos + 1)) {
                $script:TomlPos++
                $hasOffset = Read-TomlTimePart $true
                $hasTime = $true
            }
        }
    }

    if ($hasTime) {
        if ($hasOffset) {
            return New-TomlScalarNode 'DateTime' $startPos $script:TomlPos
        }
        return New-TomlScalarNode 'DateTimeLocal' $startPos $script:TomlPos
    }
    return New-TomlScalarNode 'Date' $startPos $script:TomlPos
}

function Read-TomlLocalTimeValue {
    $startPos = $script:TomlPos
    [void](Read-TomlTimePart $false)
    return New-TomlScalarNode 'Time' $startPos $script:TomlPos
}

function Read-TomlNumberToken {
    $startPos = $script:TomlPos
    while ($script:TomlPos -lt $script:TomlLen) {
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        $allowed = (($cp -ge 48 -and $cp -le 57) -or ($cp -ge 65 -and $cp -le 90) -or ($cp -ge 97 -and $cp -le 122) -or $cp -eq 95 -or $cp -eq 43 -or $cp -eq 45 -or $cp -eq 46)
        if (-not $allowed) {
            break
        }
        $script:TomlPos++
    }
    if ($script:TomlPos -eq $startPos) {
        throw 'invalid value'
    }
    $token = $script:TomlText.Substring($startPos, $script:TomlPos - $startPos)
    if ($script:RxDecInt.IsMatch($token) -or $script:RxHexInt.IsMatch($token) -or $script:RxOctInt.IsMatch($token) -or $script:RxBinInt.IsMatch($token)) {
        return New-TomlScalarNode 'Integer' $startPos $script:TomlPos
    }
    if ($script:RxFloat.IsMatch($token) -or $script:RxFloatSpecial.IsMatch($token)) {
        return New-TomlScalarNode 'Float' $startPos $script:TomlPos
    }
    throw 'invalid number'
}

function Read-TomlValue {
    if ($script:TomlPos -ge $script:TomlLen) {
        throw 'expected value'
    }
    $cp = [int][char]$script:TomlText[$script:TomlPos]

    if ($cp -eq 34) {
        if ($script:TomlPos + 2 -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos + 1]) -eq 34 -and ([int][char]$script:TomlText[$script:TomlPos + 2]) -eq 34) {
            [void](Read-TomlBasicStringMulti)
            return New-TomlScalarNode 'String' $script:TomlPos $script:TomlPos
        }
        $valueStart = $script:TomlPos
        [void](Read-TomlBasicStringSingle)
        return New-TomlScalarNode 'String' $valueStart $script:TomlPos
    }

    if ($cp -eq 39) {
        if ($script:TomlPos + 2 -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos + 1]) -eq 39 -and ([int][char]$script:TomlText[$script:TomlPos + 2]) -eq 39) {
            [void](Read-TomlLiteralStringMulti)
            return New-TomlScalarNode 'String' $script:TomlPos $script:TomlPos
        }
        $valueStart = $script:TomlPos
        [void](Read-TomlLiteralStringSingle)
        return New-TomlScalarNode 'String' $valueStart $script:TomlPos
    }

    if ($cp -eq 91) {
        return Read-TomlArray
    }
    if ($cp -eq 123) {
        return Read-TomlInlineTable
    }

    if ($cp -eq 116) {
        $startPos = $script:TomlPos
        if ($script:TomlPos + 4 -le $script:TomlLen -and $script:TomlText.Substring($script:TomlPos, 4) -ceq 'true') {
            $script:TomlPos += 4
            return New-TomlBoolNode $true $startPos $script:TomlPos
        }
        throw 'invalid boolean'
    }
    if ($cp -eq 102) {
        $startPos = $script:TomlPos
        if ($script:TomlPos + 5 -le $script:TomlLen -and $script:TomlText.Substring($script:TomlPos, 5) -ceq 'false') {
            $script:TomlPos += 5
            return New-TomlBoolNode $false $startPos $script:TomlPos
        }
        throw 'invalid boolean'
    }

    if ($cp -ge 48 -and $cp -le 57) {
        if (Test-TomlDatePrefixAt $script:TomlPos) {
            return Read-TomlDateTimeValue
        }
        if (Test-TomlTimePrefixAt $script:TomlPos) {
            return Read-TomlLocalTimeValue
        }
    }

    return Read-TomlNumberToken
}

function Read-TomlArray {
    # Current position is at '['.
    $script:TomlPos++
    $items = [System.Collections.Generic.List[object]]::new()
    Skip-TomlArrayWs
    if ($script:TomlPos -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos]) -eq 93) {
        $script:TomlPos++
        return [pscustomobject]@{
            Kind = 'Array'
            Origin = 'Scalar'
            Children = $null
            Elements = $items
            BoolValue = $false
            Start = -1
            End = -1
        }
    }

    while ($true) {
        Skip-TomlArrayWs
        if ($script:TomlPos -ge $script:TomlLen) {
            throw 'unterminated array'
        }
        $itemNode = Read-TomlValue
        [void]$items.Add($itemNode)
        Skip-TomlArrayWs
        if ($script:TomlPos -ge $script:TomlLen) {
            throw 'unterminated array'
        }
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        if ($cp -eq 44) {
            $script:TomlPos++
            Skip-TomlArrayWs
            if ($script:TomlPos -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos]) -eq 93) {
                $script:TomlPos++
                return [pscustomobject]@{
                    Kind = 'Array'
                    Origin = 'Scalar'
                    Children = $null
                    Elements = $items
                    BoolValue = $false
                    Start = -1
                    End = -1
                }
            }
            continue
        }
        if ($cp -eq 93) {
            $script:TomlPos++
            return [pscustomobject]@{
                Kind = 'Array'
                Origin = 'Scalar'
                Children = $null
                Elements = $items
                BoolValue = $false
                Start = -1
                End = -1
            }
        }
        throw 'expected comma or closing bracket in array'
    }
}

function Add-TomlKeyValue {
    param($TableNode, $Segments, $ValueNode)
    $node = $TableNode
    $lastIndex = $Segments.Count - 1
    for ($idx = 0; $idx -lt $lastIndex; $idx++) {
        $segment = $Segments[$idx]
        if (-not $node.Children.ContainsKey($segment)) {
            $newTable = New-TomlTable 'Dotted'
            $node.Children[$segment] = $newTable
            $node = $newTable
        } else {
            $child = $node.Children[$segment]
            if ($child.Kind -ne 'Table') {
                throw 'key conflicts with non-table'
            }
            if ($child.Origin -eq 'Inline' -or $child.Origin -eq 'Explicit' -or $child.Origin -eq 'ArrayElement') {
                throw 'cannot extend existing table with dotted key'
            }
            $node = $child
        }
    }
    $lastSegment = $Segments[$lastIndex]
    if ($node.Children.ContainsKey($lastSegment)) {
        throw 'duplicate key'
    }
    $node.Children[$lastSegment] = $ValueNode
}

function Read-TomlInlineTable {
    # Current position is at '{'.
    $script:TomlPos++
    $tableNode = New-TomlTable 'Inline'
    Skip-TomlSpaces
    if ($script:TomlPos -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos]) -eq 125) {
        $script:TomlPos++
        return $tableNode
    }

    while ($true) {
        Skip-TomlSpaces
        if ($script:TomlPos -ge $script:TomlLen) {
            throw 'unterminated inline table'
        }
        $keyInfo = Read-TomlKey
        Skip-TomlSpaces
        if ($script:TomlPos -ge $script:TomlLen -or ([int][char]$script:TomlText[$script:TomlPos]) -ne 61) {
            throw 'expected equals in inline table'
        }
        $script:TomlPos++
        Skip-TomlSpaces
        $valueNode = Read-TomlValue
        Add-TomlKeyValue $tableNode $keyInfo.Segments $valueNode
        Skip-TomlSpaces
        if ($script:TomlPos -ge $script:TomlLen) {
            throw 'unterminated inline table'
        }
        $cp = [int][char]$script:TomlText[$script:TomlPos]
        if ($cp -eq 44) {
            $script:TomlPos++
            Skip-TomlSpaces
            if ($script:TomlPos -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos]) -eq 125) {
                throw 'trailing comma in inline table'
            }
            continue
        }
        if ($cp -eq 125) {
            $script:TomlPos++
            return $tableNode
        }
        throw 'expected comma or closing brace in inline table'
    }
}

function Read-TomlHeader {
    param($RootTable)
    # Current position is at '['.
    $script:TomlPos++
    $isArrayHeader = $false
    if ($script:TomlPos -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos]) -eq 91) {
        $isArrayHeader = $true
        $script:TomlPos++
    }
    Skip-TomlSpaces
    $keyInfo = Read-TomlKey
    $segments = $keyInfo.Segments
    Skip-TomlSpaces
    if ($script:TomlPos -ge $script:TomlLen -or ([int][char]$script:TomlText[$script:TomlPos]) -ne 93) {
        throw 'expected closing bracket for table header'
    }
    $script:TomlPos++
    if ($isArrayHeader) {
        if ($script:TomlPos -ge $script:TomlLen -or ([int][char]$script:TomlText[$script:TomlPos]) -ne 93) {
            throw 'expected second closing bracket for array table header'
        }
        $script:TomlPos++
    }

    $node = $RootTable
    $lastIndex = $segments.Count - 1
    for ($idx = 0; $idx -lt $lastIndex; $idx++) {
        $segment = $segments[$idx]
        if (-not $node.Children.ContainsKey($segment)) {
            $newTable = New-TomlTable 'Implicit'
            $node.Children[$segment] = $newTable
            $node = $newTable
        } else {
            $child = $node.Children[$segment]
            if ($child.Kind -eq 'Table') {
                if ($child.Origin -eq 'Inline') {
                    throw 'cannot extend inline table'
                }
                $node = $child
            } elseif ($child.Kind -eq 'ArrayOfTables') {
                if ($null -eq $child.Elements -or $child.Elements.Count -lt 1) {
                    throw 'empty array of tables'
                }
                $node = $child.Elements[$child.Elements.Count - 1]
                if ($node.Kind -ne 'Table') {
                    throw 'invalid array table element'
                }
            } else {
                throw 'cannot use non-table as intermediate table'
            }
        }
    }

    $lastSegment = $segments[$lastIndex]
    if (-not $isArrayHeader) {
        if (-not $node.Children.ContainsKey($lastSegment)) {
            $newTable = New-TomlTable 'Explicit'
            $node.Children[$lastSegment] = $newTable
            return $newTable
        }
        $existing = $node.Children[$lastSegment]
        if ($existing.Kind -ne 'Table') {
            throw 'table header conflicts with existing value'
        }
        if ($existing.Origin -eq 'Implicit') {
            $existing.Origin = 'Explicit'
            return $existing
        }
        throw 'table defined more than once'
    }

    if (-not $node.Children.ContainsKey($lastSegment)) {
        $arrayNode = [pscustomobject]@{
            Kind = 'ArrayOfTables'
            Origin = 'Array'
            Children = $null
            Elements = [System.Collections.Generic.List[object]]::new()
            BoolValue = $false
            Start = -1
            End = -1
        }
        $elementTable = New-TomlTable 'ArrayElement'
        [void]$arrayNode.Elements.Add($elementTable)
        $node.Children[$lastSegment] = $arrayNode
        return $elementTable
    }

    $existing = $node.Children[$lastSegment]
    if ($existing.Kind -ne 'ArrayOfTables') {
        throw 'array table header conflicts with existing value'
    }
    $elementTable = New-TomlTable 'ArrayElement'
    [void]$existing.Elements.Add($elementTable)
    return $elementTable
}

function Read-TomlDocument {
    $rootTable = New-TomlTable 'Root'
    $script:TomlPos = 0
    if ($script:TomlLen -gt 0 -and ([int][char]$script:TomlText[0]) -eq 0xFEFF) {
        $script:TomlPos = 1
    }
    $currentTable = $rootTable

    while ($true) {
        Skip-TomlSpaces
        if ($script:TomlPos -ge $script:TomlLen) {
            break
        }
        $cp = [int][char]$script:TomlText[$script:TomlPos]

        if ($cp -eq 35) {
            Read-TomlComment
            if ($script:TomlPos -lt $script:TomlLen) {
                $nextCp = [int][char]$script:TomlText[$script:TomlPos]
                if ($nextCp -eq 10) {
                    $script:TomlPos++
                } elseif ($nextCp -eq 13) {
                    [void](Consume-TomlLineEnding)
                } else {
                    throw 'unexpected character after comment'
                }
            }
            continue
        }
        if ($cp -eq 10) {
            $script:TomlPos++
            continue
        }
        if ($cp -eq 13) {
            [void](Consume-TomlLineEnding)
            continue
        }

        if ($cp -eq 91) {
            $currentTable = Read-TomlHeader $rootTable
            Skip-TomlSpaces
            if ($script:TomlPos -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos]) -eq 35) {
                Read-TomlComment
            }
            if ($script:TomlPos -lt $script:TomlLen) {
                $nextCp = [int][char]$script:TomlText[$script:TomlPos]
                if ($nextCp -eq 10) {
                    $script:TomlPos++
                } elseif ($nextCp -eq 13) {
                    [void](Consume-TomlLineEnding)
                } else {
                    throw 'unexpected character after table header'
                }
            }
            continue
        }

        $keyInfo = Read-TomlKey
        Skip-TomlSpaces
        if ($script:TomlPos -ge $script:TomlLen -or ([int][char]$script:TomlText[$script:TomlPos]) -ne 61) {
            throw 'expected equals sign'
        }
        $script:TomlPos++
        Skip-TomlSpaces
        $valueNode = Read-TomlValue
        Add-TomlKeyValue $currentTable $keyInfo.Segments $valueNode
        Skip-TomlSpaces
        if ($script:TomlPos -lt $script:TomlLen -and ([int][char]$script:TomlText[$script:TomlPos]) -eq 35) {
            Read-TomlComment
        }
        if ($script:TomlPos -lt $script:TomlLen) {
            $nextCp = [int][char]$script:TomlText[$script:TomlPos]
            if ($nextCp -eq 10) {
                $script:TomlPos++
            } elseif ($nextCp -eq 13) {
                [void](Consume-TomlLineEnding)
            } else {
                throw 'unexpected character after value'
            }
        }
    }
    return $rootTable
}

try {
    if ($args.Count -lt 1) {
        throw 'ROOT argument is required'
    }
    $rootArg = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArg)) {
        throw 'ROOT argument must not be empty'
    }

    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    } else {
        $basePath = $PWD.ProviderPath
        $rootFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($basePath, $rootArg))
    }

    if (-not [System.IO.Directory]::Exists($rootFull)) {
        throw 'ROOT is not an existing directory'
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootFull)
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link'
    }

    $tomlPath = [System.IO.Path]::Combine($rootFull, 'monitor.toml')
    if (-not [System.IO.File]::Exists($tomlPath)) {
        throw 'monitor.toml is missing'
    }
    $tomlAttributes = [System.IO.File]::GetAttributes($tomlPath)
    if (($tomlAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'monitor.toml must not be a link'
    }
    if (($tomlAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'monitor.toml must be a regular file'
    }

    $originalBytes = [System.IO.File]::ReadAllBytes($tomlPath)
    $utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)
    try {
        $decodedText = $utf8Strict.GetString($originalBytes)
    } catch {
        throw 'monitor.toml is not valid UTF-8'
    }

    $script:TomlText = $decodedText
    $script:TomlLen = $decodedText.Length
    $script:TomlPos = 0

    $rootNode = Read-TomlDocument

    $targetNode = $rootNode
    $targetPath = @('delivery', 'alerts', 'enabled')
    foreach ($part in $targetPath) {
        if ($targetNode.Kind -ne 'Table') {
            throw 'delivery.alerts.enabled is missing or has wrong type'
        }
        if (-not $targetNode.Children.ContainsKey($part)) {
            throw 'delivery.alerts.enabled is missing'
        }
        $targetNode = $targetNode.Children[$part]
    }
    if ($targetNode.Kind -ne 'Bool') {
        throw 'delivery.alerts.enabled is not a boolean'
    }

    if ($targetNode.BoolValue) {
        exit 0
    }

    if (($targetNode.End - $targetNode.Start) -ne 5) {
        throw 'internal false token span error'
    }
    if ($decodedText.Substring($targetNode.Start, 5) -cne 'false') {
        throw 'internal false token text error'
    }

    $byteStart = $utf8Strict.GetByteCount($decodedText.Substring(0, $targetNode.Start))
    if ($byteStart + 5 -gt $originalBytes.Length) {
        throw 'internal byte offset error'
    }
    if ([System.Text.Encoding]::ASCII.GetString($originalBytes, $byteStart, 5) -cne 'false') {
        throw 'internal byte token error'
    }

    $newLength = $originalBytes.Length - 1
    $newBytes = New-Object byte[] $newLength
    [Array]::Copy($originalBytes, 0, $newBytes, 0, $byteStart)
    $replacementBytes = [byte[]](116, 114, 117, 101)
    [Array]::Copy($replacementBytes, 0, $newBytes, $byteStart, 4)
    $afterStart = $byteStart + 5
    $afterCount = $originalBytes.Length - $afterStart
    [Array]::Copy($originalBytes, $afterStart, $newBytes, $byteStart + 4, $afterCount)

    $stream = $null
    try {
        $stream = [System.IO.FileStream]::new($tomlPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $stream.Write($newBytes, 0, $newBytes.Length)
        $stream.SetLength($newBytes.Length)
        $stream.Flush($true)
    } finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
    }
} catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}

exit 0
