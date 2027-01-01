Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# TOML parser state and small helpers
# ---------------------------------------------------------------------------

$script:TomlText = ''
$script:TomlLen = 0
$script:TomlPos = 0
$script:TomlRoot = $null
$script:TomlCurrent = $null
$script:KeyParts = $null

function Stop-Toml([string]$Message) {
    throw ('TOML error at offset ' + $script:TomlPos + ': ' + $Message)
}

function New-TableNode([string]$Origin) {
    $map = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    return [pscustomobject]@{
        Kind   = 'Table'
        Value  = $null
        Map    = $map
        Origin = $Origin
        Frozen = $false
        Items  = $null
    }
}

function New-AotNode {
    $items = New-Object 'System.Collections.Generic.List[object]'
    return [pscustomobject]@{
        Kind   = 'ArrayOfTables'
        Value  = $null
        Map    = $null
        Origin = ''
        Frozen = $false
        Items  = $items
    }
}

function New-ValueNode([string]$Kind, $Value) {
    return [pscustomobject]@{
        Kind   = $Kind
        Value  = $Value
        Map    = $null
        Origin = ''
        Frozen = $false
        Items  = $null
    }
}

function Skip-TomlWs {
    while ($script:TomlPos -lt $script:TomlLen) {
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 32 -or $code -eq 9) {
            $script:TomlPos++
        }
        else {
            break
        }
    }
}

function Read-TomlNewline {
    if ($script:TomlPos -ge $script:TomlLen) { return $false }
    $code = [int]$script:TomlText[$script:TomlPos]
    if ($code -eq 10) {
        $script:TomlPos++
        return $true
    }
    if ($code -eq 13) {
        if (($script:TomlPos + 1) -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos + 1] -eq 10) {
            $script:TomlPos += 2
            return $true
        }
        Stop-Toml 'bare carriage return is not allowed'
    }
    return $false
}

function Skip-TomlComment {
    # Current position is at '#'.
    $script:TomlPos++
    while ($script:TomlPos -lt $script:TomlLen) {
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 10 -or $code -eq 13) {
            break
        }
        if ($code -eq 9 -or ($code -ge 32 -and $code -ne 127)) {
            $script:TomlPos++
        }
        else {
            Stop-Toml 'control character in comment'
        }
    }
}

function Finish-TomlLine {
    Skip-TomlWs
    if ($script:TomlPos -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos] -eq 35) {
        Skip-TomlComment
    }
    if ($script:TomlPos -ge $script:TomlLen) { return }
    $code = [int]$script:TomlText[$script:TomlPos]
    if ($code -eq 10) {
        $script:TomlPos++
        return
    }
    if ($code -eq 13) {
        if (($script:TomlPos + 1) -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos + 1] -eq 10) {
            $script:TomlPos += 2
            return
        }
        Stop-Toml 'bare carriage return is not allowed'
    }
    Stop-Toml 'unexpected character after statement'
}

function Skip-ArrayTrivia {
    while ($script:TomlPos -lt $script:TomlLen) {
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 32 -or $code -eq 9) {
            $script:TomlPos++
        }
        elseif ($code -eq 10 -or $code -eq 13) {
            [void](Read-TomlNewline)
        }
        elseif ($code -eq 35) {
            Skip-TomlComment
        }
        else {
            break
        }
    }
}

# ---------------------------------------------------------------------------
# Strings
# ---------------------------------------------------------------------------

function Read-BasicEscape([System.Text.StringBuilder]$Builder, [bool]$AllowLineEnding) {
    # Current position is at the backslash.
    if ($AllowLineEnding) {
        $look = $script:TomlPos + 1
        while ($look -lt $script:TomlLen) {
            $lookCode = [int]$script:TomlText[$look]
            if ($lookCode -eq 32 -or $lookCode -eq 9) {
                $look++
            }
            else {
                break
            }
        }
        if ($look -lt $script:TomlLen) {
            $lookCode = [int]$script:TomlText[$look]
            if ($lookCode -eq 10 -or $lookCode -eq 13) {
                $script:TomlPos = $look
                [void](Read-TomlNewline)
                while ($script:TomlPos -lt $script:TomlLen) {
                    $code = [int]$script:TomlText[$script:TomlPos]
                    if ($code -eq 32 -or $code -eq 9) {
                        $script:TomlPos++
                    }
                    elseif ($code -eq 10 -or $code -eq 13) {
                        [void](Read-TomlNewline)
                    }
                    else {
                        break
                    }
                }
                return
            }
        }
    }

    $script:TomlPos++
    if ($script:TomlPos -ge $script:TomlLen) {
        Stop-Toml 'unterminated escape sequence'
    }
    $code = [int]$script:TomlText[$script:TomlPos]
    $script:TomlPos++
    switch ($code) {
        98  { [void]$Builder.Append([char]8); return }    # b
        116 { [void]$Builder.Append([char]9); return }    # t
        110 { [void]$Builder.Append([char]10); return }   # n
        102 { [void]$Builder.Append([char]12); return }   # f
        114 { [void]$Builder.Append([char]13); return }   # r
        34  { [void]$Builder.Append([char]34); return }   # "
        92  { [void]$Builder.Append([char]92); return }   # backslash
        117 { $digits = 4 }                               # u
        85  { $digits = 8 }                               # U
        default { Stop-Toml 'invalid escape sequence' }
    }

    if (($script:TomlPos + $digits) -gt $script:TomlLen) {
        Stop-Toml 'incomplete Unicode escape'
    }
    $value = 0
    for ($i = 0; $i -lt $digits; $i++) {
        $h = [int]$script:TomlText[$script:TomlPos + $i]
        if ($h -ge 48 -and $h -le 57) {
            $digit = $h - 48
        }
        elseif ($h -ge 65 -and $h -le 70) {
            $digit = $h - 65 + 10
        }
        elseif ($h -ge 97 -and $h -le 102) {
            $digit = $h - 97 + 10
        }
        else {
            Stop-Toml 'invalid hexadecimal digit in Unicode escape'
        }
        $value = $value * 16 + $digit
    }
    $script:TomlPos += $digits
    if ($value -gt 0x10FFFF -or ($value -ge 0xD800 -and $value -le 0xDFFF)) {
        Stop-Toml 'Unicode escape is not a scalar value'
    }
    [void]$Builder.Append([char]::ConvertFromUtf32($value))
}

function Parse-BasicString {
    # Current position is at the opening quote.
    $script:TomlPos++
    $sb = New-Object System.Text.StringBuilder
    while ($script:TomlPos -lt $script:TomlLen) {
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 34) {
            $script:TomlPos++
            return $sb.ToString()
        }
        if ($code -eq 92) {
            Read-BasicEscape $sb $false
        }
        elseif ($code -eq 10 -or $code -eq 13) {
            Stop-Toml 'newline in basic string'
        }
        elseif ($code -eq 9 -or ($code -ge 32 -and $code -ne 127)) {
            [void]$sb.Append([char]$code)
            $script:TomlPos++
        }
        else {
            Stop-Toml 'control character in basic string'
        }
    }
    Stop-Toml 'unterminated basic string'
}

function Parse-MultilineBasicString {
    # Current position is at the first of three opening quotes.
    $script:TomlPos += 3
    if ($script:TomlPos -lt $script:TomlLen) {
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 10) {
            $script:TomlPos++
        }
        elseif ($code -eq 13) {
            if (($script:TomlPos + 1) -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos + 1] -eq 10) {
                $script:TomlPos += 2
            }
            else {
                Stop-Toml 'bare carriage return is not allowed'
            }
        }
    }

    $sb = New-Object System.Text.StringBuilder
    while ($script:TomlPos -lt $script:TomlLen) {
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 34) {
            $count = 0
            while (($script:TomlPos + $count) -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos + $count] -eq 34) {
                $count++
            }
            if ($count -ge 3) {
                if ($count -gt 5) {
                    Stop-Toml 'too many quotation marks in multiline basic string'
                }
                $extra = $count - 3
                for ($i = 0; $i -lt $extra; $i++) {
                    [void]$sb.Append([char]34)
                }
                $script:TomlPos += $count
                return $sb.ToString()
            }
            for ($i = 0; $i -lt $count; $i++) {
                [void]$sb.Append([char]34)
            }
            $script:TomlPos += $count
        }
        elseif ($code -eq 92) {
            Read-BasicEscape $sb $true
        }
        elseif ($code -eq 10) {
            [void]$sb.Append([char]10)
            $script:TomlPos++
        }
        elseif ($code -eq 13) {
            if (($script:TomlPos + 1) -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos + 1] -eq 10) {
                [void]$sb.Append([char]10)
                $script:TomlPos += 2
            }
            else {
                Stop-Toml 'bare carriage return is not allowed'
            }
        }
        elseif ($code -eq 9 -or ($code -ge 32 -and $code -ne 127)) {
            [void]$sb.Append([char]$code)
            $script:TomlPos++
        }
        else {
            Stop-Toml 'control character in multiline basic string'
        }
    }
    Stop-Toml 'unterminated multiline basic string'
}

function Parse-LiteralString {
    # Current position is at the opening apostrophe.
    $script:TomlPos++
    $sb = New-Object System.Text.StringBuilder
    while ($script:TomlPos -lt $script:TomlLen) {
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 39) {
            $script:TomlPos++
            return $sb.ToString()
        }
        if ($code -eq 10 -or $code -eq 13) {
            Stop-Toml 'newline in literal string'
        }
        if ($code -eq 9 -or ($code -ge 32 -and $code -ne 127)) {
            [void]$sb.Append([char]$code)
            $script:TomlPos++
        }
        else {
            Stop-Toml 'control character in literal string'
        }
    }
    Stop-Toml 'unterminated literal string'
}

function Parse-MultilineLiteralString {
    # Current position is at the first of three apostrophes.
    $script:TomlPos += 3
    if ($script:TomlPos -lt $script:TomlLen) {
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 10) {
            $script:TomlPos++
        }
        elseif ($code -eq 13) {
            if (($script:TomlPos + 1) -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos + 1] -eq 10) {
                $script:TomlPos += 2
            }
            else {
                Stop-Toml 'bare carriage return is not allowed'
            }
        }
    }

    $sb = New-Object System.Text.StringBuilder
    while ($script:TomlPos -lt $script:TomlLen) {
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 39) {
            $count = 0
            while (($script:TomlPos + $count) -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos + $count] -eq 39) {
                $count++
            }
            if ($count -ge 3) {
                if ($count -gt 5) {
                    Stop-Toml 'too many apostrophes in multiline literal string'
                }
                $extra = $count - 3
                for ($i = 0; $i -lt $extra; $i++) {
                    [void]$sb.Append([char]39)
                }
                $script:TomlPos += $count
                return $sb.ToString()
            }
            for ($i = 0; $i -lt $count; $i++) {
                [void]$sb.Append([char]39)
            }
            $script:TomlPos += $count
        }
        elseif ($code -eq 10) {
            [void]$sb.Append([char]10)
            $script:TomlPos++
        }
        elseif ($code -eq 13) {
            if (($script:TomlPos + 1) -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos + 1] -eq 10) {
                [void]$sb.Append([char]10)
                $script:TomlPos += 2
            }
            else {
                Stop-Toml 'bare carriage return is not allowed'
            }
        }
        elseif ($code -eq 9 -or ($code -ge 32 -and $code -ne 127)) {
            [void]$sb.Append([char]$code)
            $script:TomlPos++
        }
        else {
            Stop-Toml 'control character in multiline literal string'
        }
    }
    Stop-Toml 'unterminated multiline literal string'
}

# ---------------------------------------------------------------------------
# Keys
# ---------------------------------------------------------------------------

function Parse-SimpleKey {
    if ($script:TomlPos -ge $script:TomlLen) {
        Stop-Toml 'expected key'
    }
    $code = [int]$script:TomlText[$script:TomlPos]
    if ($code -eq 34) {
        $value = Parse-BasicString
        return $value
    }
    if ($code -eq 39) {
        $value = Parse-LiteralString
        return $value
    }
    $start = $script:TomlPos
    while ($script:TomlPos -lt $script:TomlLen) {
        $c = [int]$script:TomlText[$script:TomlPos]
        if (($c -ge 65 -and $c -le 90) -or ($c -ge 97 -and $c -le 122) -or
            ($c -ge 48 -and $c -le 57) -or $c -eq 95 -or $c -eq 45) {
            $script:TomlPos++
        }
        else {
            break
        }
    }
    if ($script:TomlPos -eq $start) {
        Stop-Toml 'invalid key'
    }
    return $script:TomlText.Substring($start, $script:TomlPos - $start)
}

function Parse-Key {
    $parts = New-Object 'System.Collections.Generic.List[string]'
    $part = Parse-SimpleKey
    [void]$parts.Add($part)
    while ($true) {
        Skip-TomlWs
        if ($script:TomlPos -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos] -eq 46) {
            $script:TomlPos++
            Skip-TomlWs
            $part = Parse-SimpleKey
            [void]$parts.Add($part)
        }
        else {
            break
        }
    }
    $script:KeyParts = $parts.ToArray()
}

# ---------------------------------------------------------------------------
# Numbers and date/time
# ---------------------------------------------------------------------------

$script:ReIntDec = [regex]'\A[+-]?(?:0|[1-9](?:_?[0-9])*)\z'
$script:ReIntHex = [regex]'\A0x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*\z'
$script:ReIntOct = [regex]'\A0o[0-7](?:_?[0-7])*\z'
$script:ReIntBin = [regex]'\A0b[01](?:_?[01])*\z'
$script:ReFloat = [regex]'\A[+-]?(?:(?:0|[1-9](?:_?[0-9])*)(?:\.[0-9](?:_?[0-9])*(?:[eE][+-]?[0-9](?:_?[0-9])*)?|[eE][+-]?[0-9](?:_?[0-9])*)|inf|nan)\z'
$script:ReDateTime = [regex]'\A(?<year>[0-9]{4})-(?<month>[0-9]{2})-(?<day>[0-9]{2})[Tt ](?<hour>[0-9]{2}):(?<minute>[0-9]{2}):(?<second>[0-9]{2})(?:\.[0-9]+)?(?:(?:[Zz])|(?<osign>[+-])(?<ohour>[0-9]{2}):(?<ominute>[0-9]{2}))?\z'
$script:ReLocalDate = [regex]'\A(?<year>[0-9]{4})-(?<month>[0-9]{2})-(?<day>[0-9]{2})\z'
$script:ReLocalTime = [regex]'\A(?<hour>[0-9]{2}):(?<minute>[0-9]{2}):(?<second>[0-9]{2})(?:\.[0-9]+)?\z'
$script:ReDateShape = [regex]'\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z'

function Convert-Digits([string]$Text) {
    return [int]::Parse($Text, [System.Globalization.CultureInfo]::InvariantCulture)
}

function Test-ValidDateGroups($Match) {
    $year = Convert-Digits $Match.Groups['year'].Value
    $month = Convert-Digits $Match.Groups['month'].Value
    $day = Convert-Digits $Match.Groups['day'].Value
    if ($month -lt 1 -or $month -gt 12) { return $false }
    $maxDay = 31
    if ($month -eq 2) {
        $maxDay = 28
        if (($year % 4) -eq 0 -and (($year % 100) -ne 0 -or ($year % 400) -eq 0)) {
            $maxDay = 29
        }
    }
    elseif ($month -eq 4 -or $month -eq 6 -or $month -eq 9 -or $month -eq 11) {
        $maxDay = 30
    }
    if ($day -lt 1 -or $day -gt $maxDay) { return $false }
    return $true
}

function Test-ValidTimeGroups($Match) {
    $hour = Convert-Digits $Match.Groups['hour'].Value
    $minute = Convert-Digits $Match.Groups['minute'].Value
    $second = Convert-Digits $Match.Groups['second'].Value
    if ($hour -lt 0 -or $hour -gt 23) { return $false }
    if ($minute -lt 0 -or $minute -gt 59) { return $false }
    if ($second -lt 0 -or $second -gt 60) { return $false }
    return $true
}

function Test-DateTimeToken([string]$Token, [bool]$RequireFullDateTime) {
    $m = $script:ReDateTime.Match($Token)
    if ($m.Success) {
        if (-not (Test-ValidDateGroups $m)) { return $false }
        if (-not (Test-ValidTimeGroups $m)) { return $false }
        if ($m.Groups['osign'].Success) {
            $oh = Convert-Digits $m.Groups['ohour'].Value
            $om = Convert-Digits $m.Groups['ominute'].Value
            if ($oh -lt 0 -or $oh -gt 23 -or $om -lt 0 -or $om -gt 59) { return $false }
        }
        return $true
    }
    if ($RequireFullDateTime) { return $false }

    $m = $script:ReLocalDate.Match($Token)
    if ($m.Success) {
        if (-not (Test-ValidDateGroups $m)) { return $false }
        return $true
    }
    $m = $script:ReLocalTime.Match($Token)
    if ($m.Success) {
        if (-not (Test-ValidTimeGroups $m)) { return $false }
        return $true
    }
    return $false
}

# ---------------------------------------------------------------------------
# Values
# ---------------------------------------------------------------------------

function Read-BareToken {
    $start = $script:TomlPos
    while ($script:TomlPos -lt $script:TomlLen) {
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 32 -or $code -eq 9 -or $code -eq 10 -or $code -eq 13 -or
            $code -eq 35 -or $code -eq 44 -or $code -eq 93 -or $code -eq 125) {
            break
        }
        $script:TomlPos++
    }
    if ($script:TomlPos -eq $start) {
        Stop-Toml 'expected value'
    }
    return $script:TomlText.Substring($start, $script:TomlPos - $start)
}

function Parse-Array {
    # Current position is at '['.
    $script:TomlPos++
    $items = New-Object 'System.Collections.Generic.List[object]'
    while ($true) {
        Skip-ArrayTrivia
        if ($script:TomlPos -ge $script:TomlLen) {
            Stop-Toml 'unterminated array'
        }
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 93) {
            $script:TomlPos++
            return New-ValueNode 'StaticArray' $items
        }
        $item = Parse-Value
        [void]$items.Add($item)
        Skip-ArrayTrivia
        if ($script:TomlPos -ge $script:TomlLen) {
            Stop-Toml 'unterminated array'
        }
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 44) {
            $script:TomlPos++
            continue
        }
        if ($code -eq 93) {
            $script:TomlPos++
            return New-ValueNode 'StaticArray' $items
        }
        Stop-Toml 'expected comma or closing bracket in array'
    }
}

function Parse-InlineTable {
    # Current position is at '{'.
    $script:TomlPos++
    $tableNode = New-TableNode 'Inline'
    Skip-TomlWs
    if ($script:TomlPos -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos] -eq 125) {
        $script:TomlPos++
        $tableNode.Frozen = $true
        return $tableNode
    }
    while ($true) {
        Parse-Key
        $keyParts = $script:KeyParts
        Skip-TomlWs
        if ($script:TomlPos -ge $script:TomlLen -or [int]$script:TomlText[$script:TomlPos] -ne 61) {
            Stop-Toml 'expected equals sign in inline table'
        }
        $script:TomlPos++
        Skip-TomlWs
        $valueNode = Parse-Value
        Set-TableKey $tableNode $keyParts $valueNode
        Skip-TomlWs
        if ($script:TomlPos -ge $script:TomlLen) {
            Stop-Toml 'unterminated inline table'
        }
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 44) {
            $script:TomlPos++
            Skip-TomlWs
            if ($script:TomlPos -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos] -eq 125) {
                Stop-Toml 'trailing comma in inline table'
            }
            continue
        }
        if ($code -eq 125) {
            $script:TomlPos++
            $tableNode.Frozen = $true
            return $tableNode
        }
        Stop-Toml 'expected comma or closing brace in inline table'
    }
}

function Parse-Value {
    if ($script:TomlPos -ge $script:TomlLen) {
        Stop-Toml 'expected value'
    }
    $code = [int]$script:TomlText[$script:TomlPos]
    if ($code -eq 34) {
        if (($script:TomlPos + 2) -lt $script:TomlLen -and
            [int]$script:TomlText[$script:TomlPos + 1] -eq 34 -and
            [int]$script:TomlText[$script:TomlPos + 2] -eq 34) {
            $s = Parse-MultilineBasicString
        }
        else {
            $s = Parse-BasicString
        }
        return New-ValueNode 'String' $s
    }
    if ($code -eq 39) {
        if (($script:TomlPos + 2) -lt $script:TomlLen -and
            [int]$script:TomlText[$script:TomlPos + 1] -eq 39 -and
            [int]$script:TomlText[$script:TomlPos + 2] -eq 39) {
            $s = Parse-MultilineLiteralString
        }
        else {
            $s = Parse-LiteralString
        }
        return New-ValueNode 'String' $s
    }
    if ($code -eq 91) {
        return Parse-Array
    }
    if ($code -eq 123) {
        return Parse-InlineTable
    }

    $token = Read-BareToken
    $combined = $false
    if ($script:ReDateShape.IsMatch($token)) {
        if ($script:TomlPos -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos] -eq 32) {
            if (($script:TomlPos + 3) -lt $script:TomlLen) {
                $c1 = [int]$script:TomlText[$script:TomlPos + 1]
                $c2 = [int]$script:TomlText[$script:TomlPos + 2]
                $c3 = [int]$script:TomlText[$script:TomlPos + 3]
                if ($c1 -ge 48 -and $c1 -le 57 -and $c2 -ge 48 -and $c2 -le 57 -and $c3 -eq 58) {
                    $script:TomlPos++
                    $second = Read-BareToken
                    $token = $token + ' ' + $second
                    $combined = $true
                }
            }
        }
    }

    if ($token -ceq 'true' -or $token -ceq 'false') {
        return New-ValueNode 'Boolean' $token
    }

    if ($script:ReIntDec.IsMatch($token) -or $script:ReIntHex.IsMatch($token) -or
        $script:ReIntOct.IsMatch($token) -or $script:ReIntBin.IsMatch($token)) {
        return New-ValueNode 'Integer' $token
    }
    if ($script:ReFloat.IsMatch($token)) {
        return New-ValueNode 'Float' $token
    }

    if ($combined) {
        if (Test-DateTimeToken $token $true) {
            return New-ValueNode 'DateTime' $token
        }
        Stop-Toml 'invalid date-time value'
    }
    if ($script:ReDateShape.IsMatch($token) -or
        $script:ReLocalDate.IsMatch($token) -or
        $script:ReLocalTime.IsMatch($token) -or
        $script:ReDateTime.IsMatch($token)) {
        if (Test-DateTimeToken $token $false) {
            return New-ValueNode 'DateTime' $token
        }
        Stop-Toml 'invalid date or time'
    }

    Stop-Toml 'invalid value'
}

# ---------------------------------------------------------------------------
# Tables and assignment
# ---------------------------------------------------------------------------

function Set-TableKey($BaseTable, [string[]]$KeyParts, $ValueNode) {
    $node = $BaseTable
    for ($i = 0; $i -lt ($KeyParts.Length - 1); $i++) {
        $k = $KeyParts[$i]
        if (-not $node.Map.ContainsKey($k)) {
            $child = New-TableNode 'Dotted'
            $node.Map.Add($k, $child)
            $node = $child
        }
        else {
            $child = $node.Map[$k]
            if ($child.Kind -ne 'Table') {
                Stop-Toml 'key attempts to use a non-table value as a table'
            }
            if ($child.Frozen) {
                Stop-Toml 'cannot extend an inline table'
            }
            if ($child.Origin -eq 'Header') {
                Stop-Toml 'dotted key cannot redefine an explicitly declared table'
            }
            if ($child.Origin -eq 'ImplicitHeader') {
                $child.Origin = 'Dotted'
            }
            $node = $child
        }
    }
    $last = $KeyParts[$KeyParts.Length - 1]
    if ($node.Map.ContainsKey($last)) {
        Stop-Toml 'duplicate key'
    }
    $node.Map.Add($last, $ValueNode)
}

function Resolve-HeaderParent([string[]]$KeyParts) {
    $node = $script:TomlRoot
    $lastParent = $KeyParts.Length - 2
    for ($i = 0; $i -le $lastParent; $i++) {
        $k = $KeyParts[$i]
        if (-not $node.Map.ContainsKey($k)) {
            $child = New-TableNode 'ImplicitHeader'
            $node.Map.Add($k, $child)
            $node = $child
        }
        else {
            $child = $node.Map[$k]
            if ($child.Kind -eq 'Table') {
                if ($child.Frozen) {
                    Stop-Toml 'cannot use an inline table as a table path'
                }
                $node = $child
            }
            elseif ($child.Kind -eq 'ArrayOfTables') {
                if ($child.Items.Count -eq 0) {
                    Stop-Toml 'empty array of tables'
                }
                $node = $child.Items[$child.Items.Count - 1]
            }
            else {
                Stop-Toml 'table path crosses a non-table value'
            }
        }
    }
    return $node
}

function Parse-TableHeader {
    $isArrayHeader = $false
    if (($script:TomlPos + 1) -lt $script:TomlLen -and [int]$script:TomlText[$script:TomlPos + 1] -eq 91) {
        $isArrayHeader = $true
        $script:TomlPos += 2
    }
    else {
        $script:TomlPos++
    }
    Skip-TomlWs
    Parse-Key
    $keyParts = $script:KeyParts
    Skip-TomlWs

    if ($isArrayHeader) {
        if (($script:TomlPos + 1) -ge $script:TomlLen -or
            [int]$script:TomlText[$script:TomlPos] -ne 93 -or
            [int]$script:TomlText[$script:TomlPos + 1] -ne 93) {
            Stop-Toml 'expected closing array-table brackets'
        }
        $script:TomlPos += 2
        $parent = Resolve-HeaderParent $keyParts
        $last = $keyParts[$keyParts.Length - 1]
        if ($parent.Map.ContainsKey($last)) {
            $entry = $parent.Map[$last]
            if ($entry.Kind -ne 'ArrayOfTables') {
                Stop-Toml 'cannot redefine a non-array-table as an array of tables'
            }
            $elem = New-TableNode 'ArrayElement'
            [void]$entry.Items.Add($elem)
            $script:TomlCurrent = $elem
        }
        else {
            $aot = New-AotNode
            $elem = New-TableNode 'ArrayElement'
            [void]$aot.Items.Add($elem)
            $parent.Map.Add($last, $aot)
            $script:TomlCurrent = $elem
        }
    }
    else {
        if ($script:TomlPos -ge $script:TomlLen -or [int]$script:TomlText[$script:TomlPos] -ne 93) {
            Stop-Toml 'expected closing table bracket'
        }
        $script:TomlPos++
        $parent = Resolve-HeaderParent $keyParts
        $last = $keyParts[$keyParts.Length - 1]
        if ($parent.Map.ContainsKey($last)) {
            $entry = $parent.Map[$last]
            if ($entry.Kind -ne 'Table') {
                Stop-Toml 'cannot redefine a non-table as a table'
            }
            if ($entry.Frozen) {
                Stop-Toml 'cannot redefine an inline table'
            }
            if ($entry.Origin -eq 'Header') {
                Stop-Toml 'table declared more than once'
            }
            if ($entry.Origin -eq 'Dotted') {
                Stop-Toml 'cannot redefine a table created by dotted keys'
            }
            if ($entry.Origin -ne 'ImplicitHeader' -and $entry.Origin -ne 'Root') {
                Stop-Toml 'cannot redefine table'
            }
            $entry.Origin = 'Header'
            $script:TomlCurrent = $entry
        }
        else {
            $entry = New-TableNode 'Header'
            $parent.Map.Add($last, $entry)
            $script:TomlCurrent = $entry
        }
    }
}

function Parse-DocumentKeyValue {
    Parse-Key
    $keyParts = $script:KeyParts
    Skip-TomlWs
    if ($script:TomlPos -ge $script:TomlLen -or [int]$script:TomlText[$script:TomlPos] -ne 61) {
        Stop-Toml 'expected equals sign'
    }
    $script:TomlPos++
    Skip-TomlWs
    $valueNode = Parse-Value
    Set-TableKey $script:TomlCurrent $keyParts $valueNode
}

function Parse-TomlDocument([string]$Text) {
    $script:TomlText = $Text
    $script:TomlLen = $Text.Length
    $script:TomlPos = 0
    if ($script:TomlLen -gt 0 -and [int]$Text[0] -eq 0xFEFF) {
        $script:TomlPos = 1
    }
    $script:TomlRoot = New-TableNode 'Root'
    $script:TomlCurrent = $script:TomlRoot
    $script:KeyParts = $null

    while ($true) {
        Skip-TomlWs
        if ($script:TomlPos -ge $script:TomlLen) { break }
        $code = [int]$script:TomlText[$script:TomlPos]
        if ($code -eq 35) {
            Skip-TomlComment
            Finish-TomlLine
            continue
        }
        if ($code -eq 10 -or $code -eq 13) {
            [void](Read-TomlNewline)
            continue
        }
        if ($code -eq 91) {
            Parse-TableHeader
        }
        else {
            Parse-DocumentKeyValue
        }
        Finish-TomlLine
    }
    return $script:TomlRoot
}

# ---------------------------------------------------------------------------
# File-level work
# ---------------------------------------------------------------------------

function Get-ProjectName($RootNode) {
    if (-not $RootNode.Map.ContainsKey('project')) {
        throw 'missing project table'
    }
    $projectNode = $RootNode.Map['project']
    if ($projectNode.Kind -ne 'Table') {
        throw 'project is not a table'
    }
    if (-not $projectNode.Map.ContainsKey('name')) {
        throw 'missing project.name'
    }
    $nameNode = $projectNode.Map['name']
    if ($nameNode.Kind -ne 'String') {
        throw 'project.name is not a string'
    }
    $nameValue = [string]$nameNode.Value
    if ($nameValue.Length -eq 0) {
        throw 'project.name is empty'
    }
    return $nameValue
}

function ConvertTo-JsonStringLiteral([string]$Value) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append([char]34)
    for ($i = 0; $i -lt $Value.Length; $i++) {
        $code = [int]$Value[$i]
        if ($code -eq 34) {
            [void]$sb.Append('\"')
        }
        elseif ($code -eq 92) {
            [void]$sb.Append('\\')
        }
        elseif ($code -eq 8) {
            [void]$sb.Append('\b')
        }
        elseif ($code -eq 9) {
            [void]$sb.Append('\t')
        }
        elseif ($code -eq 10) {
            [void]$sb.Append('\n')
        }
        elseif ($code -eq 12) {
            [void]$sb.Append('\f')
        }
        elseif ($code -eq 13) {
            [void]$sb.Append('\r')
        }
        elseif ($code -lt 32) {
            [void]$sb.Append('\u')
            [void]$sb.Append($code.ToString('x4', [System.Globalization.CultureInfo]::InvariantCulture))
        }
        else {
            [void]$sb.Append([char]$code)
        }
    }
    [void]$sb.Append([char]34)
    return $sb.ToString()
}

$exitCode = 0
try {
    if ($args.Count -ne 1) {
        throw 'exactly one argument (ROOT) is required'
    }
    $rootArg = [string]$args[0]
    if ($rootArg.Length -eq 0) {
        throw 'ROOT must not be empty'
    }

    $pwdPath = (Get-Location).ProviderPath
    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    }
    else {
        $rootFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($pwdPath, $rootArg))
    }
    if (-not [System.IO.Directory]::Exists($rootFull)) {
        throw 'ROOT is not an existing directory'
    }

    $srcFull = [System.IO.Path]::Combine($rootFull, 'src')
    if (-not [System.IO.Directory]::Exists($srcFull)) {
        throw 'missing src directory'
    }

    $outPath = [System.IO.Path]::Combine($rootFull, 'names.json')
    if ([System.IO.Directory]::Exists($outPath)) {
        throw 'names.json is a directory'
    }

    # Enumerate all regular files named exactly pyproject.toml under src.
    $pendingDirs = New-Object 'System.Collections.Generic.Stack[string]'
    $pendingDirs.Push($srcFull)
    $candidateFiles = New-Object 'System.Collections.Generic.List[string]'
    while ($pendingDirs.Count -gt 0) {
        $dirPath = $pendingDirs.Pop()
        foreach ($filePath in [System.IO.Directory]::GetFiles($dirPath)) {
            $leafName = [System.IO.Path]::GetFileName($filePath)
            if ([string]::Equals($leafName, 'pyproject.toml', [System.StringComparison]::Ordinal)) {
                [void]$candidateFiles.Add($filePath)
            }
        }
        foreach ($subdirPath in [System.IO.Directory]::GetDirectories($dirPath)) {
            $pendingDirs.Push($subdirPath)
        }
    }

    $fileArray = $candidateFiles.ToArray()
    [System.Array]::Sort($fileArray, [System.StringComparer]::Ordinal)

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $names = New-Object 'System.Collections.Generic.List[string]'

    foreach ($tomlPath in $fileArray) {
        $bytes = [System.IO.File]::ReadAllBytes($tomlPath)
        try {
            $tomlText = $strictUtf8.GetString($bytes)
        }
        catch {
            throw ('invalid UTF-8 in ' + $tomlPath)
        }
        $docRoot = Parse-TomlDocument $tomlText
        $projectName = Get-ProjectName $docRoot
        [void]$names.Add([string]$projectName)
    }

    $sortedNames = $names.ToArray()
    [System.Array]::Sort($sortedNames, [System.StringComparer]::Ordinal)

    $jsonBuilder = New-Object System.Text.StringBuilder
    [void]$jsonBuilder.Append('[')
    for ($i = 0; $i -lt $sortedNames.Length; $i++) {
        if ($i -gt 0) {
            [void]$jsonBuilder.Append(',')
        }
        [void]$jsonBuilder.Append((ConvertTo-JsonStringLiteral $sortedNames[$i]))
    }
    [void]$jsonBuilder.Append(']')

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $outBytes = $utf8NoBom.GetBytes($jsonBuilder.ToString())
    [System.IO.File]::WriteAllBytes($outPath, $outBytes)
    $exitCode = 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    $exitCode = 1
}

exit $exitCode
