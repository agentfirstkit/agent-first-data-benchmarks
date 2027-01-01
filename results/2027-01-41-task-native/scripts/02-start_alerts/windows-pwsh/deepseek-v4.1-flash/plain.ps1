$ErrorActionPreference = 'Stop'

$regexOptions = [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
$rxDateHead = [regex]::new('\G([0-9]{4})-([0-9]{2})-([0-9]{2})(?:[Tt ]([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\.([0-9]+))?(?:([Zz])|([+-])([0-9]{2}):([0-9]{2}))?)?', $regexOptions)
$rxDateTimeFull = [regex]::new('^([0-9]{4})-([0-9]{2})-([0-9]{2})(?:[Tt ]([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\.([0-9]+))?(?:([Zz])|([+-])([0-9]{2}):([0-9]{2}))?)?$', $regexOptions)
$rxLocalTime = [regex]::new('^([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\.([0-9]+))?$', $regexOptions)
$rxSpecialFloat = [regex]::new('^[+-]?(?:inf|nan)$', $regexOptions)
$rxDecInt = [regex]::new('^[+-]?(?:0|[1-9](?:_?[0-9])*)$', $regexOptions)
$rxHexInt = [regex]::new('^0x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*$', $regexOptions)
$rxOctInt = [regex]::new('^0o[0-7](?:_?[0-7])*$', $regexOptions)
$rxBinInt = [regex]::new('^0b[01](?:_?[01])*$', $regexOptions)
$rxFloat = [regex]::new('^[+-]?(?:0|[1-9](?:_?[0-9])*)(?:(?:\.[0-9](?:_?[0-9])*)(?:[eE][+-]?[0-9](?:_?[0-9])*)?|(?:[eE][+-]?[0-9](?:_?[0-9])*))$', $regexOptions)

function New-TomlTableNode {
    param([string]$Origin, [bool]$IsInline)
    $entries = New-Object 'System.Collections.Generic.Dictionary[string,object]' -ArgumentList ([System.StringComparer]::Ordinal)
    return [pscustomobject]@{
        Kind     = 'Table'
        Start    = 0
        End      = 0
        Value    = $null
        Origin   = $Origin
        Inline   = $IsInline
        Entries  = $entries
        Elements = $null
    }
}

function New-TomlAotNode {
    $elements = New-Object 'System.Collections.Generic.List[object]'
    return [pscustomobject]@{
        Kind     = 'ArrayTable'
        Start    = 0
        End      = 0
        Value    = $null
        Origin   = ''
        Inline   = $false
        Entries  = $null
        Elements = $elements
    }
}

function New-TomlScalarNode {
    param([string]$Kind, [object]$Value, [int]$Start, [int]$End)
    return [pscustomobject]@{
        Kind     = $Kind
        Start    = $Start
        End      = $End
        Value    = $Value
        Origin   = ''
        Inline   = $false
        Entries  = $null
        Elements = $null
    }
}

function New-TomlArrayNode {
    param([int]$Start, [int]$End)
    return [pscustomobject]@{
        Kind     = 'Array'
        Start    = $Start
        End      = $End
        Value    = $null
        Origin   = ''
        Inline   = $false
        Entries  = $null
        Elements = $null
    }
}

function Skip-TomlWs {
    param($State)
    while ($State.Pos -lt $State.Len) {
        $code = [int]$State.Text[$State.Pos]
        if ($code -eq 32 -or $code -eq 9) {
            $State.Pos = $State.Pos + 1
        } else {
            break
        }
    }
}

function Parse-TomlComment {
    param($State)
    if ($State.Pos -ge $State.Len -or $State.Text[$State.Pos] -ne '#') {
        throw 'Expected comment'
    }
    $State.Pos = $State.Pos + 1
    while ($State.Pos -lt $State.Len) {
        $code = [int]$State.Text[$State.Pos]
        if ($code -eq 10 -or $code -eq 13) {
            break
        }
        if (($code -lt 32 -and $code -ne 9) -or $code -eq 127) {
            throw 'Control character in comment'
        }
        $State.Pos = $State.Pos + 1
    }
}

function Skip-TomlArrayWs {
    param($State)
    while ($State.Pos -lt $State.Len) {
        $code = [int]$State.Text[$State.Pos]
        if ($code -eq 32 -or $code -eq 9 -or $code -eq 10) {
            $State.Pos = $State.Pos + 1
        } elseif ($code -eq 13) {
            if ($State.Pos + 1 -lt $State.Len -and [int]$State.Text[$State.Pos + 1] -eq 10) {
                $State.Pos = $State.Pos + 2
            } else {
                throw 'Lone CR is not valid TOML'
            }
        } elseif ($code -eq 35) {
            Parse-TomlComment $State
        } else {
            break
        }
    }
}

function Expect-TomlLineEnd {
    param($State)
    Skip-TomlWs $State
    if ($State.Pos -lt $State.Len -and $State.Text[$State.Pos] -eq '#') {
        Parse-TomlComment $State
    }
    if ($State.Pos -ge $State.Len) {
        return
    }
    $code = [int]$State.Text[$State.Pos]
    if ($code -eq 10) {
        $State.Pos = $State.Pos + 1
        return
    }
    if ($code -eq 13) {
        if ($State.Pos + 1 -lt $State.Len -and [int]$State.Text[$State.Pos + 1] -eq 10) {
            $State.Pos = $State.Pos + 2
            return
        }
        throw 'Lone CR is not valid TOML'
    }
    throw 'Unexpected character at end of line'
}

function Read-TomlBasicEscape {
    param($State)
    if ($State.Pos -ge $State.Len -or $State.Text[$State.Pos] -ne '\') {
        throw 'Expected escape'
    }
    $State.Pos = $State.Pos + 1
    if ($State.Pos -ge $State.Len) {
        throw 'Unterminated escape sequence'
    }
    $ch = $State.Text[$State.Pos]
    $simple = $false
    $outText = ''
    if ($ch -ceq 'b') { $outText = [string][char]8; $simple = $true }
    elseif ($ch -ceq 't') { $outText = [string][char]9; $simple = $true }
    elseif ($ch -ceq 'n') { $outText = [string][char]10; $simple = $true }
    elseif ($ch -ceq 'f') { $outText = [string][char]12; $simple = $true }
    elseif ($ch -ceq 'r') { $outText = [string][char]13; $simple = $true }
    elseif ($ch -ceq '"') { $outText = '"'; $simple = $true }
    elseif ($ch -ceq '\') { $outText = '\'; $simple = $true }
    if ($simple) {
        $State.Pos = $State.Pos + 1
        return $outText
    }
    if ($ch -ceq 'u' -or $ch -ceq 'U') {
        $digits = 4
        if ($ch -ceq 'U') { $digits = 8 }
        $hexStart = $State.Pos + 1
        if ($hexStart + $digits -gt $State.Len) {
            throw 'Incomplete Unicode escape'
        }
        $hexText = $State.Text.Substring($hexStart, $digits)
        for ($hi = 0; $hi -lt $digits; $hi = $hi + 1) {
            $hc = [int]$hexText[$hi]
            $okHex = (($hc -ge 48 -and $hc -le 57) -or ($hc -ge 65 -and $hc -le 70) -or ($hc -ge 97 -and $hc -le 102))
            if (-not $okHex) {
                throw 'Invalid Unicode escape'
            }
        }
        $codePoint = [Convert]::ToInt32($hexText, 16)
        if ($codePoint -gt 1114111 -or ($codePoint -ge 55296 -and $codePoint -le 57343)) {
            throw 'Invalid Unicode scalar value'
        }
        $decoded = [char]::ConvertFromUtf32($codePoint)
        $State.Pos = $State.Pos + 1 + $digits
        return $decoded
    }
    throw 'Invalid escape sequence'
}

function Parse-TomlBasicStringNode {
    param($State)
    $startPos = $State.Pos
    $isMulti = $false
    if ($startPos + 2 -lt $State.Len -and
        $State.Text[$startPos] -eq '"' -and
        $State.Text[$startPos + 1] -eq '"' -and
        $State.Text[$startPos + 2] -eq '"') {
        $isMulti = $true
        $State.Pos = $startPos + 3
        if ($State.Pos -lt $State.Len) {
            $code0 = [int]$State.Text[$State.Pos]
            if ($code0 -eq 10) {
                $State.Pos = $State.Pos + 1
            } elseif ($code0 -eq 13) {
                if ($State.Pos + 1 -lt $State.Len -and [int]$State.Text[$State.Pos + 1] -eq 10) {
                    $State.Pos = $State.Pos + 2
                } else {
                    throw 'Lone CR is not valid TOML'
                }
            }
        }
    } else {
        $State.Pos = $startPos + 1
    }

    $builder = New-Object System.Text.StringBuilder
    while ($true) {
        if ($State.Pos -ge $State.Len) {
            throw 'Unterminated basic string'
        }
        $ch = $State.Text[$State.Pos]
        $code = [int]$ch
        if ($isMulti) {
            if ($ch -eq '"') {
                $runLen = 0
                while (($State.Pos + $runLen -lt $State.Len) -and ($State.Text[$State.Pos + $runLen] -eq '"')) {
                    $runLen = $runLen + 1
                }
                if ($runLen -ge 3) {
                    if ($runLen -gt 5) {
                        throw 'Too many quotation marks in multiline basic string'
                    }
                    $contentQuotes = $runLen - 3
                    for ($qi = 0; $qi -lt $contentQuotes; $qi = $qi + 1) {
                        [void]$builder.Append('"')
                    }
                    $State.Pos = $State.Pos + $runLen
                    $endPos = $State.Pos
                    return (New-TomlScalarNode 'String' $builder.ToString() $startPos $endPos)
                }
                for ($qi = 0; $qi -lt $runLen; $qi = $qi + 1) {
                    [void]$builder.Append('"')
                }
                $State.Pos = $State.Pos + $runLen
                continue
            }
            if ($ch -eq '\') {
                $scanPos = $State.Pos + 1
                while ($scanPos -lt $State.Len) {
                    $sc = [int]$State.Text[$scanPos]
                    if ($sc -eq 32 -or $sc -eq 9) {
                        $scanPos = $scanPos + 1
                    } else {
                        break
                    }
                }
                $isLineEndBackslash = $false
                if ($scanPos -lt $State.Len) {
                    $sc = [int]$State.Text[$scanPos]
                    if ($sc -eq 10) {
                        $isLineEndBackslash = $true
                        $scanPos = $scanPos + 1
                    } elseif ($sc -eq 13) {
                        if ($scanPos + 1 -lt $State.Len -and [int]$State.Text[$scanPos + 1] -eq 10) {
                            $isLineEndBackslash = $true
                            $scanPos = $scanPos + 2
                        } else {
                            throw 'Lone CR is not valid TOML'
                        }
                    }
                }
                if ($isLineEndBackslash) {
                    $State.Pos = $scanPos
                    while ($State.Pos -lt $State.Len) {
                        $wc = [int]$State.Text[$State.Pos]
                        if ($wc -eq 32 -or $wc -eq 9 -or $wc -eq 10) {
                            $State.Pos = $State.Pos + 1
                        } elseif ($wc -eq 13) {
                            if ($State.Pos + 1 -lt $State.Len -and [int]$State.Text[$State.Pos + 1] -eq 10) {
                                $State.Pos = $State.Pos + 2
                            } else {
                                throw 'Lone CR is not valid TOML'
                            }
                        } else {
                            break
                        }
                    }
                    continue
                }
                $decodedText = Read-TomlBasicEscape $State
                [void]$builder.Append($decodedText)
                continue
            }
            if ($code -eq 10) {
                [void]$builder.Append([string][char]10)
                $State.Pos = $State.Pos + 1
                continue
            }
            if ($code -eq 13) {
                if ($State.Pos + 1 -lt $State.Len -and [int]$State.Text[$State.Pos + 1] -eq 10) {
                    [void]$builder.Append([string][char]13)
                    [void]$builder.Append([string][char]10)
                    $State.Pos = $State.Pos + 2
                    continue
                }
                throw 'Lone CR is not valid TOML'
            }
        } else {
            if ($ch -eq '"') {
                $State.Pos = $State.Pos + 1
                $endPos = $State.Pos
                return (New-TomlScalarNode 'String' $builder.ToString() $startPos $endPos)
            }
            if ($ch -eq '\') {
                $decodedText = Read-TomlBasicEscape $State
                [void]$builder.Append($decodedText)
                continue
            }
            if ($code -eq 10 -or $code -eq 13) {
                throw 'Newline in single-line basic string'
            }
        }
        if (($code -lt 32 -and $code -ne 9) -or $code -eq 127) {
            throw 'Control character in string'
        }
        [void]$builder.Append($ch)
        $State.Pos = $State.Pos + 1
    }
}

function Parse-TomlLiteralStringNode {
    param($State)
    $startPos = $State.Pos
    $isMulti = $false
    if ($startPos + 2 -lt $State.Len -and
        $State.Text[$startPos] -eq "'" -and
        $State.Text[$startPos + 1] -eq "'" -and
        $State.Text[$startPos + 2] -eq "'") {
        $isMulti = $true
        $State.Pos = $startPos + 3
        if ($State.Pos -lt $State.Len) {
            $code0 = [int]$State.Text[$State.Pos]
            if ($code0 -eq 10) {
                $State.Pos = $State.Pos + 1
            } elseif ($code0 -eq 13) {
                if ($State.Pos + 1 -lt $State.Len -and [int]$State.Text[$State.Pos + 1] -eq 10) {
                    $State.Pos = $State.Pos + 2
                } else {
                    throw 'Lone CR is not valid TOML'
                }
            }
        }
    } else {
        $State.Pos = $startPos + 1
    }

    $builder = New-Object System.Text.StringBuilder
    while ($true) {
        if ($State.Pos -ge $State.Len) {
            throw 'Unterminated literal string'
        }
        $ch = $State.Text[$State.Pos]
        $code = [int]$ch
        if ($isMulti) {
            if ($ch -eq "'") {
                $runLen = 0
                while (($State.Pos + $runLen -lt $State.Len) -and ($State.Text[$State.Pos + $runLen] -eq "'")) {
                    $runLen = $runLen + 1
                }
                if ($runLen -ge 3) {
                    if ($runLen -gt 5) {
                        throw 'Too many quotation marks in multiline literal string'
                    }
                    $contentQuotes = $runLen - 3
                    for ($qi = 0; $qi -lt $contentQuotes; $qi = $qi + 1) {
                        [void]$builder.Append("'")
                    }
                    $State.Pos = $State.Pos + $runLen
                    $endPos = $State.Pos
                    return (New-TomlScalarNode 'String' $builder.ToString() $startPos $endPos)
                }
                for ($qi = 0; $qi -lt $runLen; $qi = $qi + 1) {
                    [void]$builder.Append("'")
                }
                $State.Pos = $State.Pos + $runLen
                continue
            }
            if ($code -eq 10) {
                [void]$builder.Append([string][char]10)
                $State.Pos = $State.Pos + 1
                continue
            }
            if ($code -eq 13) {
                if ($State.Pos + 1 -lt $State.Len -and [int]$State.Text[$State.Pos + 1] -eq 10) {
                    [void]$builder.Append([string][char]13)
                    [void]$builder.Append([string][char]10)
                    $State.Pos = $State.Pos + 2
                    continue
                }
                throw 'Lone CR is not valid TOML'
            }
        } else {
            if ($ch -eq "'") {
                $State.Pos = $State.Pos + 1
                $endPos = $State.Pos
                return (New-TomlScalarNode 'String' $builder.ToString() $startPos $endPos)
            }
            if ($code -eq 10 -or $code -eq 13) {
                throw 'Newline in single-line literal string'
            }
        }
        if (($code -lt 32 -and $code -ne 9) -or $code -eq 127) {
            throw 'Control character in string'
        }
        [void]$builder.Append($ch)
        $State.Pos = $State.Pos + 1
    }
}

function Parse-TomlKeyPath {
    param($State)
    $parts = New-Object 'System.Collections.Generic.List[string]'
    while ($true) {
        if ($State.Pos -ge $State.Len) {
            throw 'Expected key'
        }
        $ch = $State.Text[$State.Pos]
        if ($ch -eq '"') {
            if ($State.Pos + 2 -lt $State.Len -and
                $State.Text[$State.Pos + 1] -eq '"' -and
                $State.Text[$State.Pos + 2] -eq '"') {
                throw 'Multiline string cannot be used as a key'
            }
            $keyNode = Parse-TomlBasicStringNode $State
            $parts.Add([string]$keyNode.Value)
        } elseif ($ch -eq "'") {
            if ($State.Pos + 2 -lt $State.Len -and
                $State.Text[$State.Pos + 1] -eq "'" -and
                $State.Text[$State.Pos + 2] -eq "'") {
                throw 'Multiline string cannot be used as a key'
            }
            $keyNode = Parse-TomlLiteralStringNode $State
            $parts.Add([string]$keyNode.Value)
        } else {
            $keyStart = $State.Pos
            while ($State.Pos -lt $State.Len) {
                $kc = [int]$State.Text[$State.Pos]
                $isBare = (($kc -ge 65 -and $kc -le 90) -or ($kc -ge 97 -and $kc -le 122) -or
                           ($kc -ge 48 -and $kc -le 57) -or $kc -eq 45 -or $kc -eq 95)
                if ($isBare) {
                    $State.Pos = $State.Pos + 1
                } else {
                    break
                }
            }
            if ($State.Pos -eq $keyStart) {
                throw 'Invalid key'
            }
            $parts.Add($State.Text.Substring($keyStart, $State.Pos - $keyStart))
        }
        $afterKey = $State.Pos
        Skip-TomlWs $State
        if ($State.Pos -lt $State.Len -and $State.Text[$State.Pos] -eq '.') {
            $State.Pos = $State.Pos + 1
            Skip-TomlWs $State
            continue
        } else {
            $State.Pos = $afterKey
            break
        }
    }
    return ,([string[]]$parts.ToArray())
}

function Test-TomlDateTimeText {
    param([string]$Text)
    $m = $rxDateTimeFull.Match($Text)
    if (-not $m.Success) {
        return $false
    }
    $year = [int]$m.Groups[1].Value
    $month = [int]$m.Groups[2].Value
    $day = [int]$m.Groups[3].Value
    if ($month -lt 1 -or $month -gt 12) { return $false }
    $monthDays = @(31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)
    $maxDay = $monthDays[$month - 1]
    $isLeap = (($year % 4 -eq 0) -and (($year % 100 -ne 0) -or ($year % 400 -eq 0)))
    if ($month -eq 2 -and $isLeap) { $maxDay = 29 }
    if ($day -lt 1 -or $day -gt $maxDay) { return $false }
    if ($m.Groups[4].Success) {
        $hour = [int]$m.Groups[4].Value
        $minute = [int]$m.Groups[5].Value
        $second = [int]$m.Groups[6].Value
        if ($hour -lt 0 -or $hour -gt 23) { return $false }
        if ($minute -lt 0 -or $minute -gt 59) { return $false }
        if ($second -lt 0 -or $second -gt 60) { return $false }
        if ($m.Groups[9].Success) {
            $offHour = [int]$m.Groups[10].Value
            $offMinute = [int]$m.Groups[11].Value
            if ($offHour -lt 0 -or $offHour -gt 23) { return $false }
            if ($offMinute -lt 0 -or $offMinute -gt 59) { return $false }
        }
    }
    return $true
}

function Test-TomlLocalTimeText {
    param([string]$Text)
    $m = $rxLocalTime.Match($Text)
    if (-not $m.Success) { return $false }
    $hour = [int]$m.Groups[1].Value
    $minute = [int]$m.Groups[2].Value
    $second = [int]$m.Groups[3].Value
    if ($hour -lt 0 -or $hour -gt 23) { return $false }
    if ($minute -lt 0 -or $minute -gt 59) { return $false }
    if ($second -lt 0 -or $second -gt 60) { return $false }
    return $true
}

function Test-TomlBoundaryChar {
    param([int]$Code)
    if ($Code -eq -1) { return $true }
    if ($Code -eq 32 -or $Code -eq 9 -or $Code -eq 10 -or $Code -eq 13) { return $true }
    if ($Code -eq 44 -or $Code -eq 93 -or $Code -eq 125 -or $Code -eq 35) { return $true }
    return $false
}

function Parse-TomlValue {
    param($State)
    if ($State.Pos -ge $State.Len) {
        throw 'Expected value'
    }
    $ch = $State.Text[$State.Pos]
    if ($ch -eq '"') {
        return (Parse-TomlBasicStringNode $State)
    }
    if ($ch -eq "'") {
        return (Parse-TomlLiteralStringNode $State)
    }
    if ($ch -eq '[') {
        return (Parse-TomlArrayNode $State)
    }
    if ($ch -eq '{') {
        return (Parse-TomlInlineTableNode $State)
    }

    $startPos = $State.Pos
    $codeFirst = [int]$ch
    if ($codeFirst -ge 48 -and $codeFirst -le 57) {
        $dateMatch = $rxDateHead.Match($State.Text, $State.Pos)
        if ($dateMatch.Success) {
            $afterPos = $State.Pos + $dateMatch.Length
            $boundaryCode = -1
            if ($afterPos -lt $State.Len) {
                $boundaryCode = [int]$State.Text[$afterPos]
            }
            if (Test-TomlBoundaryChar $boundaryCode) {
                $candidate = $dateMatch.Value
                if (Test-TomlDateTimeText $candidate) {
                    $State.Pos = $afterPos
                    return (New-TomlScalarNode 'DateTime' $candidate $startPos $afterPos)
                }
                throw 'Invalid date or date-time value'
            }
        }
    }

    $tokenStart = $State.Pos
    while ($State.Pos -lt $State.Len) {
        $tc = [int]$State.Text[$State.Pos]
        if (Test-TomlBoundaryChar $tc) {
            break
        }
        $State.Pos = $State.Pos + 1
    }
    if ($State.Pos -eq $tokenStart) {
        throw 'Invalid value'
    }
    $token = $State.Text.Substring($tokenStart, $State.Pos - $tokenStart)
    $tokenEnd = $State.Pos

    if ($token -ceq 'true') {
        return (New-TomlScalarNode 'Boolean' $true $tokenStart $tokenEnd)
    }
    if ($token -ceq 'false') {
        return (New-TomlScalarNode 'Boolean' $false $tokenStart $tokenEnd)
    }

    if ($rxSpecialFloat.IsMatch($token)) {
        return (New-TomlScalarNode 'Float' $token $tokenStart $tokenEnd)
    }

    if (Test-TomlLocalTimeText $token) {
        return (New-TomlScalarNode 'DateTime' $token $tokenStart $tokenEnd)
    }

    if (Test-TomlDateTimeText $token) {
        return (New-TomlScalarNode 'DateTime' $token $tokenStart $tokenEnd)
    }

    if ($rxDecInt.IsMatch($token) -or $rxHexInt.IsMatch($token) -or $rxOctInt.IsMatch($token) -or $rxBinInt.IsMatch($token)) {
        return (New-TomlScalarNode 'Integer' $token $tokenStart $tokenEnd)
    }

    if ($rxFloat.IsMatch($token)) {
        return (New-TomlScalarNode 'Float' $token $tokenStart $tokenEnd)
    }

    throw 'Invalid value'
}

function Add-TomlKeyValue {
    param($TableNode, [string[]]$KeyParts, $ValueNode)
    $current = $TableNode
    for ($idx = 0; $idx -lt ($KeyParts.Length - 1); $idx = $idx + 1) {
        $part = [string]$KeyParts[$idx]
        if (-not $current.Entries.ContainsKey($part)) {
            $newTable = New-TomlTableNode 'Dotted' $false
            $current.Entries.Add($part, $newTable)
            $current = $newTable
        } else {
            $existing = $current.Entries[$part]
            if ($existing.Kind -ne 'Table') {
                throw 'Key conflicts with an existing value'
            }
            if ($existing.Inline) {
                throw 'Cannot extend an inline table'
            }
            if ($existing.Origin -eq 'Header' -or $existing.Origin -eq 'ImplicitHeader' -or $existing.Origin -eq 'ArrayElement') {
                throw 'Dotted key cannot extend a table defined by a header'
            }
            $current = $existing
        }
    }
    $lastKey = [string]$KeyParts[$KeyParts.Length - 1]
    if ($current.Entries.ContainsKey($lastKey)) {
        throw 'Duplicate key'
    }
    $current.Entries.Add($lastKey, $ValueNode)
}

function Parse-TomlArrayNode {
    param($State)
    $startPos = $State.Pos
    $State.Pos = $State.Pos + 1
    $node = New-TomlArrayNode $startPos $startPos
    Skip-TomlArrayWs $State
    if ($State.Pos -ge $State.Len) {
        throw 'Unterminated array'
    }
    if ($State.Text[$State.Pos] -eq ']') {
        $State.Pos = $State.Pos + 1
        $node.End = $State.Pos
        return $node
    }
    while ($true) {
        if ($State.Pos -ge $State.Len) {
            throw 'Unterminated array'
        }
        $elementNode = Parse-TomlValue $State
        Skip-TomlArrayWs $State
        if ($State.Pos -ge $State.Len) {
            throw 'Unterminated array'
        }
        $sep = $State.Text[$State.Pos]
        if ($sep -eq ',') {
            $State.Pos = $State.Pos + 1
            Skip-TomlArrayWs $State
            if ($State.Pos -ge $State.Len) {
                throw 'Unterminated array'
            }
            if ($State.Text[$State.Pos] -eq ']') {
                $State.Pos = $State.Pos + 1
                break
            }
            continue
        } elseif ($sep -eq ']') {
            $State.Pos = $State.Pos + 1
            break
        } else {
            throw 'Expected comma or closing bracket in array'
        }
    }
    $node.End = $State.Pos
    return $node
}

function Parse-TomlInlineTableNode {
    param($State)
    $startPos = $State.Pos
    $State.Pos = $State.Pos + 1
    $node = New-TomlTableNode 'Inline' $true
    $node.Start = $startPos
    Skip-TomlWs $State
    if ($State.Pos -ge $State.Len) {
        throw 'Unterminated inline table'
    }
    if ($State.Text[$State.Pos] -eq '}') {
        $State.Pos = $State.Pos + 1
        $node.End = $State.Pos
        return $node
    }
    while ($true) {
        if ($State.Pos -ge $State.Len) {
            throw 'Unterminated inline table'
        }
        $codeStart = [int]$State.Text[$State.Pos]
        if ($codeStart -eq 10 -or $codeStart -eq 13) {
            throw 'Newline is not allowed in an inline table'
        }
        $keyParts = Parse-TomlKeyPath $State
        Skip-TomlWs $State
        if ($State.Pos -ge $State.Len -or $State.Text[$State.Pos] -ne '=') {
            throw 'Expected equals sign in inline table'
        }
        $State.Pos = $State.Pos + 1
        Skip-TomlWs $State
        if ($State.Pos -ge $State.Len) {
            throw 'Expected value in inline table'
        }
        $valNode = Parse-TomlValue $State
        Add-TomlKeyValue $node $keyParts $valNode
        Skip-TomlWs $State
        if ($State.Pos -ge $State.Len) {
            throw 'Unterminated inline table'
        }
        $sep = $State.Text[$State.Pos]
        if ($sep -eq ',') {
            $State.Pos = $State.Pos + 1
            Skip-TomlWs $State
            if ($State.Pos -ge $State.Len) {
                throw 'Unterminated inline table'
            }
            if ($State.Text[$State.Pos] -eq '}') {
                throw 'Trailing comma is not allowed in an inline table'
            }
            continue
        } elseif ($sep -eq '}') {
            $State.Pos = $State.Pos + 1
            break
        } else {
            throw 'Expected comma or closing brace in inline table'
        }
    }
    $node.End = $State.Pos
    return $node
}

function Set-TomlTableHeader {
    param($RootNode, [string[]]$KeyParts, [bool]$IsArrayTable)
    $current = $RootNode
    for ($idx = 0; $idx -lt ($KeyParts.Length - 1); $idx = $idx + 1) {
        $part = [string]$KeyParts[$idx]
        if (-not $current.Entries.ContainsKey($part)) {
            $implicit = New-TomlTableNode 'ImplicitHeader' $false
            $current.Entries.Add($part, $implicit)
            $current = $implicit
        } else {
            $existing = $current.Entries[$part]
            if ($existing.Kind -eq 'Table') {
                if ($existing.Inline) {
                    throw 'Cannot define a table inside an inline table'
                }
                $current = $existing
            } elseif ($existing.Kind -eq 'ArrayTable') {
                if ($existing.Elements.Count -eq 0) {
                    throw 'Invalid array of tables'
                }
                $current = $existing.Elements[$existing.Elements.Count - 1]
            } else {
                throw 'Table header conflicts with an existing value'
            }
        }
    }
    $finalKey = [string]$KeyParts[$KeyParts.Length - 1]
    if ($IsArrayTable) {
        if (-not $current.Entries.ContainsKey($finalKey)) {
            $aotNode = New-TomlAotNode
            $elementNode = New-TomlTableNode 'ArrayElement' $false
            $aotNode.Elements.Add($elementNode)
            $current.Entries.Add($finalKey, $aotNode)
            return $elementNode
        }
        $existing = $current.Entries[$finalKey]
        if ($existing.Kind -ne 'ArrayTable') {
            throw 'Array table header conflicts with an existing value'
        }
        $elementNode = New-TomlTableNode 'ArrayElement' $false
        $existing.Elements.Add($elementNode)
        return $elementNode
    }

    if (-not $current.Entries.ContainsKey($finalKey)) {
        $tableNode = New-TomlTableNode 'Header' $false
        $current.Entries.Add($finalKey, $tableNode)
        return $tableNode
    }
    $existing = $current.Entries[$finalKey]
    if ($existing.Kind -ne 'Table') {
        throw 'Table header conflicts with an existing value'
    }
    if ($existing.Inline) {
        throw 'Cannot redefine an inline table'
    }
    if ($existing.Origin -eq 'ImplicitHeader') {
        $existing.Origin = 'Header'
        return $existing
    }
    if ($existing.Origin -eq 'Header') {
        throw 'Duplicate table header'
    }
    if ($existing.Origin -eq 'Dotted') {
        throw 'Table header cannot redefine a dotted-key table'
    }
    throw 'Invalid table header redefinition'
}

function Parse-TomlDocument {
    param([string]$DocumentText)
    $state = [pscustomobject]@{
        Text = $DocumentText
        Len  = $DocumentText.Length
        Pos  = 0
    }
    if ($state.Len -gt 0 -and [int]$state.Text[0] -eq 65279) {
        $state.Pos = 1
    }
    $rootNode = New-TomlTableNode 'Root' $false
    $currentTable = $rootNode
    while ($true) {
        Skip-TomlWs $state
        if ($state.Pos -ge $state.Len) {
            break
        }
        $ch = $state.Text[$state.Pos]
        $code = [int]$ch
        if ($code -eq 10) {
            $state.Pos = $state.Pos + 1
            continue
        }
        if ($code -eq 13) {
            if ($state.Pos + 1 -lt $state.Len -and [int]$state.Text[$state.Pos + 1] -eq 10) {
                $state.Pos = $state.Pos + 2
                continue
            }
            throw 'Lone CR is not valid TOML'
        }
        if ($ch -eq '#') {
            Parse-TomlComment $state
            Expect-TomlLineEnd $state
            continue
        }
        if ($ch -eq '[') {
            $isArrayTable = $false
            if ($state.Pos + 1 -lt $state.Len -and $state.Text[$state.Pos + 1] -eq '[') {
                $isArrayTable = $true
                $state.Pos = $state.Pos + 2
            } else {
                $state.Pos = $state.Pos + 1
            }
            Skip-TomlWs $state
            $headerParts = Parse-TomlKeyPath $state
            Skip-TomlWs $state
            if ($isArrayTable) {
                if ($state.Pos + 1 -ge $state.Len -or $state.Text[$state.Pos] -ne ']' -or $state.Text[$state.Pos + 1] -ne ']') {
                    throw 'Expected closing double bracket'
                }
                $state.Pos = $state.Pos + 2
            } else {
                if ($state.Pos -ge $state.Len -or $state.Text[$state.Pos] -ne ']') {
                    throw 'Expected closing bracket'
                }
                $state.Pos = $state.Pos + 1
            }
            Expect-TomlLineEnd $state
            $currentTable = Set-TomlTableHeader $rootNode $headerParts $isArrayTable
            continue
        }
        $keyParts = Parse-TomlKeyPath $state
        Skip-TomlWs $state
        if ($state.Pos -ge $state.Len -or $state.Text[$state.Pos] -ne '=') {
            throw 'Expected equals sign'
        }
        $state.Pos = $state.Pos + 1
        Skip-TomlWs $state
        if ($state.Pos -ge $state.Len) {
            throw 'Expected value'
        }
        $valueNode = Parse-TomlValue $state
        Add-TomlKeyValue $currentTable $keyParts $valueNode
        Expect-TomlLineEnd $state
    }
    return $rootNode
}

$exitCode = 1
try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one argument: ROOT'
    }
    $rootArg = [string]$args[0]
    if ($rootArg.Length -eq 0) {
        throw 'ROOT must not be empty'
    }
    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    } else {
        $baseDir = (Get-Location -PSProvider FileSystem).ProviderPath
        $rootFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($baseDir, $rootArg))
    }
    $rootAttr = [System.IO.File]::GetAttributes($rootFull)
    if (($rootAttr -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT is not a directory'
    }
    if (($rootAttr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link'
    }
    $monitorPath = [System.IO.Path]::Combine($rootFull, 'monitor.toml')
    $monitorAttr = [System.IO.File]::GetAttributes($monitorPath)
    if (($monitorAttr -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'monitor.toml is not a regular file'
    }
    if (($monitorAttr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'monitor.toml must not be a link'
    }
    $rawBytes = [System.IO.File]::ReadAllBytes($monitorPath)
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    try {
        $documentText = $strictUtf8.GetString($rawBytes)
    } catch {
        throw 'monitor.toml is not valid UTF-8'
    }
    $rootNode = Parse-TomlDocument $documentText

    $deliveryNode = $null
    if (-not $rootNode.Entries.ContainsKey('delivery')) {
        throw 'Missing field delivery'
    }
    $deliveryNode = $rootNode.Entries['delivery']
    if ($deliveryNode.Kind -ne 'Table') {
        throw 'Field delivery is not a table'
    }
    if (-not $deliveryNode.Entries.ContainsKey('alerts')) {
        throw 'Missing field delivery.alerts'
    }
    $alertsNode = $deliveryNode.Entries['alerts']
    if ($alertsNode.Kind -ne 'Table') {
        throw 'Field delivery.alerts is not a table'
    }
    if (-not $alertsNode.Entries.ContainsKey('enabled')) {
        throw 'Missing field delivery.alerts.enabled'
    }
    $enabledNode = $alertsNode.Entries['enabled']
    if ($enabledNode.Kind -ne 'Boolean') {
        throw 'Field delivery.alerts.enabled is not a boolean'
    }
    if ($enabledNode.Value -eq $true) {
        throw 'Field delivery.alerts.enabled is already true'
    }
    $updatedText = $documentText.Substring(0, $enabledNode.Start) + 'true' + $documentText.Substring($enabledNode.End)
    $updatedBytes = $strictUtf8.GetBytes($updatedText)
    [System.IO.File]::WriteAllBytes($monitorPath, $updatedBytes)
    $exitCode = 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    $exitCode = 1
}
exit $exitCode
