class JsonReader {
    [string]$Text
    [int]$Pos
    [int]$Len

    JsonReader([string]$text) {
        $this.Text = $text
        $this.Pos = 0
        $this.Len = $text.Length
    }

    [void] SkipWhitespace() {
        while ($this.Pos -lt $this.Len) {
            $code = [int]$this.Text[$this.Pos]
            if ($code -eq 32 -or $code -eq 9 -or $code -eq 13 -or $code -eq 10) {
                $this.Pos = $this.Pos + 1
            } else {
                break
            }
        }
    }

    [object] ParseDocument() {
        $this.SkipWhitespace()
        if ($this.Pos -ge $this.Len) {
            throw "Empty JSON document."
        }
        $parsedValue = $this.ParseValue()
        $this.SkipWhitespace()
        if ($this.Pos -ne $this.Len) {
            throw "Unexpected characters after JSON value."
        }
        return $parsedValue
    }

    [object] ParseValue() {
        $this.SkipWhitespace()
        if ($this.Pos -ge $this.Len) {
            throw "Unexpected end of JSON."
        }
        $code = [int]$this.Text[$this.Pos]
        if ($code -eq 123) {
            return $this.ParseObject()
        }
        if ($code -eq 91) {
            return $this.ParseArray()
        }
        if ($code -eq 34) {
            return $this.ParseString()
        }
        if ($code -eq 116) {
            $this.ExpectLiteral('true')
            return $true
        }
        if ($code -eq 102) {
            $this.ExpectLiteral('false')
            return $false
        }
        if ($code -eq 110) {
            $this.ExpectLiteral('null')
            return $null
        }
        if ($code -eq 45 -or ($code -ge 48 -and $code -le 57)) {
            return $this.ParseNumber()
        }
        throw "Invalid JSON value."
    }

    [void] ExpectLiteral([string]$literal) {
        if (($this.Pos + $literal.Length) -gt $this.Len) {
            throw "Incomplete JSON literal."
        }
        $candidate = $this.Text.Substring($this.Pos, $literal.Length)
        if ($candidate -cne $literal) {
            throw "Invalid JSON literal."
        }
        $this.Pos = $this.Pos + $literal.Length
    }

    [object] ParseObject() {
        $this.Pos = $this.Pos + 1
        $dictionary = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
        $this.SkipWhitespace()
        if ($this.Pos -lt $this.Len -and [int]$this.Text[$this.Pos] -eq 125) {
            $this.Pos = $this.Pos + 1
            return $dictionary
        }
        while ($true) {
            $this.SkipWhitespace()
            if ($this.Pos -ge $this.Len -or [int]$this.Text[$this.Pos] -ne 34) {
                throw "Expected JSON object key."
            }
            $keyText = $this.ParseString()
            $this.SkipWhitespace()
            if ($this.Pos -ge $this.Len -or [int]$this.Text[$this.Pos] -ne 58) {
                throw "Expected colon after JSON object key."
            }
            $this.Pos = $this.Pos + 1
            $itemValue = $this.ParseValue()
            if ($dictionary.ContainsKey($keyText)) {
                throw "Duplicate JSON object key after decoding."
            }
            $dictionary.Add($keyText, $itemValue)
            $this.SkipWhitespace()
            if ($this.Pos -ge $this.Len) {
                throw "Unterminated JSON object."
            }
            $separatorCode = [int]$this.Text[$this.Pos]
            if ($separatorCode -eq 44) {
                $this.Pos = $this.Pos + 1
                continue
            }
            if ($separatorCode -eq 125) {
                $this.Pos = $this.Pos + 1
                break
            }
            throw "Expected comma or closing brace in JSON object."
        }
        return $dictionary
    }

    [object] ParseArray() {
        $this.Pos = $this.Pos + 1
        $list = [System.Collections.Generic.List[object]]::new()
        $this.SkipWhitespace()
        if ($this.Pos -lt $this.Len -and [int]$this.Text[$this.Pos] -eq 93) {
            $this.Pos = $this.Pos + 1
            return $list
        }
        while ($true) {
            $itemValue = $this.ParseValue()
            $list.Add($itemValue)
            $this.SkipWhitespace()
            if ($this.Pos -ge $this.Len) {
                throw "Unterminated JSON array."
            }
            $separatorCode = [int]$this.Text[$this.Pos]
            if ($separatorCode -eq 44) {
                $this.Pos = $this.Pos + 1
                continue
            }
            if ($separatorCode -eq 93) {
                $this.Pos = $this.Pos + 1
                break
            }
            throw "Expected comma or closing bracket in JSON array."
        }
        return $list
    }

    [string] ParseString() {
        $this.Pos = $this.Pos + 1
        $builder = [System.Text.StringBuilder]::new()
        while ($true) {
            if ($this.Pos -ge $this.Len) {
                throw "Unterminated JSON string."
            }
            $code = [int]$this.Text[$this.Pos]
            if ($code -eq 34) {
                $this.Pos = $this.Pos + 1
                return $builder.ToString()
            }
            if ($code -lt 32) {
                throw "Unescaped control character in JSON string."
            }
            if ($code -eq 92) {
                $this.Pos = $this.Pos + 1
                if ($this.Pos -ge $this.Len) {
                    throw "Unterminated JSON escape."
                }
                $escapeCode = [int]$this.Text[$this.Pos]
                if ($escapeCode -eq 34) {
                    [void]$builder.Append([char]34)
                    $this.Pos = $this.Pos + 1
                } elseif ($escapeCode -eq 92) {
                    [void]$builder.Append([char]92)
                    $this.Pos = $this.Pos + 1
                } elseif ($escapeCode -eq 47) {
                    [void]$builder.Append([char]47)
                    $this.Pos = $this.Pos + 1
                } elseif ($escapeCode -eq 98) {
                    [void]$builder.Append([char]8)
                    $this.Pos = $this.Pos + 1
                } elseif ($escapeCode -eq 102) {
                    [void]$builder.Append([char]12)
                    $this.Pos = $this.Pos + 1
                } elseif ($escapeCode -eq 110) {
                    [void]$builder.Append([char]10)
                    $this.Pos = $this.Pos + 1
                } elseif ($escapeCode -eq 114) {
                    [void]$builder.Append([char]13)
                    $this.Pos = $this.Pos + 1
                } elseif ($escapeCode -eq 116) {
                    [void]$builder.Append([char]9)
                    $this.Pos = $this.Pos + 1
                } elseif ($escapeCode -eq 117) {
                    $this.Pos = $this.Pos + 1
                    if (($this.Pos + 4) -gt $this.Len) {
                        throw "Incomplete Unicode escape in JSON string."
                    }
                    $hexText = $this.Text.Substring($this.Pos, 4)
                    for ($hexIndex = 0; $hexIndex -lt 4; $hexIndex = $hexIndex + 1) {
                        $hexCode = [int]$hexText[$hexIndex]
                        $isHex = ($hexCode -ge 48 -and $hexCode -le 57) -or ($hexCode -ge 65 -and $hexCode -le 70) -or ($hexCode -ge 97 -and $hexCode -le 102)
                        if (-not $isHex) {
                            throw "Invalid Unicode escape in JSON string."
                        }
                    }
                    $codeUnit = [System.Convert]::ToInt32($hexText, 16)
                    [void]$builder.Append([char]$codeUnit)
                    $this.Pos = $this.Pos + 4
                } else {
                    throw "Invalid JSON escape."
                }
            } else {
                [void]$builder.Append([char]$code)
                $this.Pos = $this.Pos + 1
            }
        }
        return ''
    }

    [int] ParseNumber() {
        if ([int]$this.Text[$this.Pos] -eq 45) {
            $this.Pos = $this.Pos + 1
            if ($this.Pos -ge $this.Len) {
                throw "Invalid JSON number."
            }
        }
        if ($this.Pos -ge $this.Len) {
            throw "Invalid JSON number."
        }
        $firstDigitCode = [int]$this.Text[$this.Pos]
        if ($firstDigitCode -eq 48) {
            $this.Pos = $this.Pos + 1
            if ($this.Pos -lt $this.Len) {
                $afterZeroCode = [int]$this.Text[$this.Pos]
                if ($afterZeroCode -ge 48 -and $afterZeroCode -le 57) {
                    throw "Leading zero in JSON number."
                }
            }
        } elseif ($firstDigitCode -ge 49 -and $firstDigitCode -le 57) {
            $this.Pos = $this.Pos + 1
            while ($this.Pos -lt $this.Len) {
                $digitCode = [int]$this.Text[$this.Pos]
                if ($digitCode -ge 48 -and $digitCode -le 57) {
                    $this.Pos = $this.Pos + 1
                } else {
                    break
                }
            }
        } else {
            throw "Invalid JSON number."
        }
        if ($this.Pos -lt $this.Len -and [int]$this.Text[$this.Pos] -eq 46) {
            $this.Pos = $this.Pos + 1
            if ($this.Pos -ge $this.Len) {
                throw "Invalid JSON number fraction."
            }
            $fractionCount = 0
            while ($this.Pos -lt $this.Len) {
                $fractionCode = [int]$this.Text[$this.Pos]
                if ($fractionCode -ge 48 -and $fractionCode -le 57) {
                    $this.Pos = $this.Pos + 1
                    $fractionCount = $fractionCount + 1
                } else {
                    break
                }
            }
            if ($fractionCount -eq 0) {
                throw "Invalid JSON number fraction."
            }
        }
        if ($this.Pos -lt $this.Len) {
            $expCode = [int]$this.Text[$this.Pos]
            if ($expCode -eq 101 -or $expCode -eq 69) {
                $this.Pos = $this.Pos + 1
                if ($this.Pos -lt $this.Len) {
                    $signCode = [int]$this.Text[$this.Pos]
                    if ($signCode -eq 43 -or $signCode -eq 45) {
                        $this.Pos = $this.Pos + 1
                    }
                }
                if ($this.Pos -ge $this.Len) {
                    throw "Invalid JSON number exponent."
                }
                $exponentCount = 0
                while ($this.Pos -lt $this.Len) {
                    $expDigitCode = [int]$this.Text[$this.Pos]
                    if ($expDigitCode -ge 48 -and $expDigitCode -le 57) {
                        $this.Pos = $this.Pos + 1
                        $exponentCount = $exponentCount + 1
                    } else {
                        break
                    }
                }
                if ($exponentCount -eq 0) {
                    throw "Invalid JSON number exponent."
                }
            }
        }
        return 0
    }
}

function Assert-RegularFile {
    param(
        [string]$FilePath
    )
    if (-not [System.IO.File]::Exists($FilePath)) {
        throw "Required input file is missing."
    }
    $fileAttributes = [System.IO.File]::GetAttributes($FilePath)
    if (([int]$fileAttributes -band [int][System.IO.FileAttributes]::Directory) -ne 0) {
        throw "Expected a regular file."
    }
    if (([int]$fileAttributes -band [int][System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Links are not allowed."
    }
}

function Read-Utf8Text {
    param(
        [string]$FilePath
    )
    $rawBytes = [System.IO.File]::ReadAllBytes($FilePath)
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $decodedText = $strictUtf8.GetString($rawBytes)
    if ($decodedText.Length -gt 0 -and [int]$decodedText[0] -eq 0xFEFF) {
        $decodedText = $decodedText.Substring(1)
    }
    return $decodedText
}

function Get-GateLines {
    param(
        [string]$TextValue
    )
    $lineList = [System.Collections.Generic.List[string]]::new()
    if ($TextValue.Length -eq 0) {
        return ,$lineList
    }
    $segmentStart = 0
    for ($scanIndex = 0; $scanIndex -lt $TextValue.Length; $scanIndex = $scanIndex + 1) {
        if ([int]$TextValue[$scanIndex] -eq 10) {
            $segmentEnd = $scanIndex
            if ($segmentEnd -gt $segmentStart -and [int]$TextValue[$segmentEnd - 1] -eq 13) {
                $segmentEnd = $segmentEnd - 1
            }
            $lineList.Add($TextValue.Substring($segmentStart, $segmentEnd - $segmentStart))
            $segmentStart = $scanIndex + 1
        }
    }
    if ($segmentStart -lt $TextValue.Length) {
        $lineList.Add($TextValue.Substring($segmentStart, $TextValue.Length - $segmentStart))
    }
    return ,$lineList
}

function Get-UnicodeScalars {
    param(
        [string]$TextValue
    )
    $scalarList = [System.Collections.Generic.List[int]]::new()
    $scanIndex = 0
    while ($scanIndex -lt $TextValue.Length) {
        $charCode = [int]$TextValue[$scanIndex]
        if ($charCode -ge 0xD800 -and $charCode -le 0xDBFF -and ($scanIndex + 1) -lt $TextValue.Length) {
            $nextCode = [int]$TextValue[$scanIndex + 1]
            if ($nextCode -ge 0xDC00 -and $nextCode -le 0xDFFF) {
                $scalarCode = 0x10000 + (($charCode - 0xD800) * 0x400) + ($nextCode - 0xDC00)
                $scalarList.Add($scalarCode)
                $scanIndex = $scanIndex + 2
                continue
            }
        }
        $scalarList.Add($charCode)
        $scanIndex = $scanIndex + 1
    }
    return $scalarList.ToArray()
}

function Compare-UnicodeScalarOrder {
    param(
        [string]$LeftText,
        [string]$RightText
    )
    $leftScalars = @(Get-UnicodeScalars $LeftText)
    $rightScalars = @(Get-UnicodeScalars $RightText)
    $commonLength = [System.Math]::Min($leftScalars.Count, $rightScalars.Count)
    for ($compareIndex = 0; $compareIndex -lt $commonLength; $compareIndex = $compareIndex + 1) {
        if ($leftScalars[$compareIndex] -lt $rightScalars[$compareIndex]) {
            return -1
        }
        if ($leftScalars[$compareIndex] -gt $rightScalars[$compareIndex]) {
            return 1
        }
    }
    if ($leftScalars.Count -lt $rightScalars.Count) {
        return -1
    }
    if ($leftScalars.Count -gt $rightScalars.Count) {
        return 1
    }
    return 0
}

function ConvertTo-JsonStringLiteral {
    param(
        [string]$TextValue
    )
    $builder = [System.Text.StringBuilder]::new()
    [void]$builder.Append([char]34)
    $scanIndex = 0
    while ($scanIndex -lt $TextValue.Length) {
        $charCode = [int]$TextValue[$scanIndex]
        if ($charCode -eq 34) {
            [void]$builder.Append('\"')
        } elseif ($charCode -eq 92) {
            [void]$builder.Append('\\')
        } elseif ($charCode -eq 8) {
            [void]$builder.Append('\b')
        } elseif ($charCode -eq 12) {
            [void]$builder.Append('\f')
        } elseif ($charCode -eq 10) {
            [void]$builder.Append('\n')
        } elseif ($charCode -eq 13) {
            [void]$builder.Append('\r')
        } elseif ($charCode -eq 9) {
            [void]$builder.Append('\t')
        } elseif ($charCode -lt 32) {
            [void]$builder.Append('\u')
            [void]$builder.Append($charCode.ToString('x4', [System.Globalization.CultureInfo]::InvariantCulture))
        } elseif ($charCode -ge 0xD800 -and $charCode -le 0xDBFF) {
            if (($scanIndex + 1) -lt $TextValue.Length) {
                $nextCode = [int]$TextValue[$scanIndex + 1]
                if ($nextCode -ge 0xDC00 -and $nextCode -le 0xDFFF) {
                    [void]$builder.Append($TextValue[$scanIndex])
                    [void]$builder.Append($TextValue[$scanIndex + 1])
                    $scanIndex = $scanIndex + 1
                } else {
                    [void]$builder.Append('\u')
                    [void]$builder.Append($charCode.ToString('x4', [System.Globalization.CultureInfo]::InvariantCulture))
                }
            } else {
                [void]$builder.Append('\u')
                [void]$builder.Append($charCode.ToString('x4', [System.Globalization.CultureInfo]::InvariantCulture))
            }
        } elseif ($charCode -ge 0xDC00 -and $charCode -le 0xDFFF) {
            [void]$builder.Append('\u')
            [void]$builder.Append($charCode.ToString('x4', [System.Globalization.CultureInfo]::InvariantCulture))
        } else {
            [void]$builder.Append($TextValue[$scanIndex])
        }
        $scanIndex = $scanIndex + 1
    }
    [void]$builder.Append([char]34)
    return $builder.ToString()
}

$ErrorActionPreference = 'Stop'
$finalExitCode = 1

try {
    if ($args.Count -ne 1) {
        throw "Exactly one argument is required."
    }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) {
        throw "Root path is empty."
    }
    $currentDirectory = [System.IO.Directory]::GetCurrentDirectory()
    if ([System.IO.Path]::IsPathRooted($rootArgument)) {
        $rootFullPath = [System.IO.Path]::GetFullPath($rootArgument)
    } else {
        $combinedPath = [System.IO.Path]::Combine($currentDirectory, $rootArgument)
        $rootFullPath = [System.IO.Path]::GetFullPath($combinedPath)
    }
    if (-not [System.IO.Directory]::Exists($rootFullPath)) {
        throw "Root is not a directory."
    }
    $rootAttributes = [System.IO.File]::GetAttributes($rootFullPath)
    if (([int]$rootAttributes -band [int][System.IO.FileAttributes]::Directory) -eq 0) {
        throw "Root is not a directory."
    }
    if (([int]$rootAttributes -band [int][System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Root must not be a link."
    }

    $gatePath = [System.IO.Path]::Combine($rootFullPath, 'gate.jsonl')
    $groupsPath = [System.IO.Path]::Combine($rootFullPath, 'groups.json')
    $routePath = [System.IO.Path]::Combine($rootFullPath, 'route.json')

    Assert-RegularFile -FilePath $gatePath
    Assert-RegularFile -FilePath $groupsPath
    if ([System.IO.Directory]::Exists($routePath)) {
        throw "Output path is a directory."
    }
    if ([System.IO.File]::Exists($routePath)) {
        Assert-RegularFile -FilePath $routePath
    }

    $gateText = Read-Utf8Text -FilePath $gatePath
    $gateLines = Get-GateLines -TextValue $gateText
    if ($gateLines.Count -eq 0) {
        throw "Gate log is empty."
    }
    $sawResult = $false
    for ($lineIndex = 0; $lineIndex -lt $gateLines.Count; $lineIndex = $lineIndex + 1) {
        $lineReader = [JsonReader]::new($gateLines[$lineIndex])
        $recordValue = $lineReader.ParseDocument()
        if (-not ($recordValue -is [System.Collections.IDictionary])) {
            throw "Gate line is not a JSON object."
        }
        if ($sawResult) {
            throw "Trailing record after result."
        }
        if (-not $recordValue.ContainsKey('kind')) {
            throw "Gate record has no kind."
        }
        $kindValue = $recordValue['kind']
        if (-not ($kindValue -is [System.String])) {
            throw "Gate record kind is not a string."
        }
        if ($kindValue -ceq 'result') {
            if (-not $recordValue.ContainsKey('result')) {
                throw "Result record has no result payload."
            }
            $resultPayload = $recordValue['result']
            if (-not ($resultPayload -is [System.Collections.IDictionary])) {
                throw "Result payload is not a JSON object."
            }
            if (-not $resultPayload.ContainsKey('ready')) {
                throw "Result payload has no ready field."
            }
            $readyValue = $resultPayload['ready']
            if (-not ($readyValue -is [System.Boolean])) {
                throw "Result ready is not a boolean."
            }
            if (-not $readyValue) {
                throw "Result is not ready."
            }
            $sawResult = $true
        } elseif ($kindValue -ceq 'log' -or $kindValue -ceq 'progress') {
            if (-not $recordValue.ContainsKey($kindValue)) {
                throw "Gate record has no matching payload."
            }
            if ($null -eq $recordValue[$kindValue]) {
                throw "Gate record payload is null."
            }
        } else {
            throw "Unsupported gate record kind."
        }
    }
    if (-not $sawResult) {
        throw "Gate log has no result record."
    }

    $groupsText = Read-Utf8Text -FilePath $groupsPath
    $groupsReader = [JsonReader]::new($groupsText)
    $groupsRoot = $groupsReader.ParseDocument()
    if ((-not ($groupsRoot -is [System.Collections.IList])) -or ($groupsRoot -is [System.Collections.IDictionary])) {
        throw "groups.json root is not a JSON array."
    }

    $uniqueNames = [System.Collections.Generic.List[string]]::new()
    $seenNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)

    for ($groupIndex = 0; $groupIndex -lt $groupsRoot.Count; $groupIndex = $groupIndex + 1) {
        $groupValue = $groupsRoot[$groupIndex]
        if (-not ($groupValue -is [System.Collections.IDictionary])) {
            throw "Group is not a JSON object."
        }
        if (-not $groupValue.ContainsKey('members')) {
            throw "Group has no members field."
        }
        $membersValue = $groupValue['members']
        if ((-not ($membersValue -is [System.Collections.IList])) -or ($membersValue -is [System.Collections.IDictionary])) {
            throw "Group members is not a JSON array."
        }
        for ($memberIndex = 0; $memberIndex -lt $membersValue.Count; $memberIndex = $memberIndex + 1) {
            $memberValue = $membersValue[$memberIndex]
            if (-not ($memberValue -is [System.Collections.IDictionary])) {
                throw "Member is not a JSON object."
            }
            if (-not $memberValue.ContainsKey('enabled')) {
                throw "Member has no enabled field."
            }
            $enabledValue = $memberValue['enabled']
            if (-not ($enabledValue -is [System.Boolean])) {
                throw "Member enabled is not a boolean."
            }
            if ($enabledValue) {
                if (-not $memberValue.ContainsKey('primary')) {
                    throw "Enabled member has no primary field."
                }
                $primaryValue = $memberValue['primary']
                if (-not ($primaryValue -is [System.Boolean])) {
                    throw "Member primary is not a boolean."
                }
                if (-not $memberValue.ContainsKey('name')) {
                    throw "Enabled member has no name field."
                }
                $nameValue = $memberValue['name']
                if (-not ($nameValue -is [System.String])) {
                    throw "Member name is not a string."
                }
                if ($nameValue.Length -eq 0) {
                    throw "Member name is empty."
                }
                if ($primaryValue) {
                    if (-not $seenNames.Contains($nameValue)) {
                        [void]$seenNames.Add($nameValue)
                        $uniqueNames.Add($nameValue)
                    }
                }
            }
        }
    }

    if ($uniqueNames.Count -ne 2) {
        throw "Expected exactly two distinct qualifying names."
    }
    $firstName = $uniqueNames[0]
    $secondName = $uniqueNames[1]
    if ((Compare-UnicodeScalarOrder -LeftText $firstName -RightText $secondName) -gt 0) {
        $swapName = $firstName
        $firstName = $secondName
        $secondName = $swapName
    }

    $firstLiteral = ConvertTo-JsonStringLiteral -TextValue $firstName
    $secondLiteral = ConvertTo-JsonStringLiteral -TextValue $secondName
    $routeJson = '[' + $firstLiteral + ',' + $secondLiteral + ']'
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    $routeBytes = $utf8NoBom.GetBytes($routeJson)

    $temporaryPath = [System.IO.Path]::Combine($rootFullPath, ('.route-' + [System.Guid]::NewGuid().ToString('N') + '.tmp'))
    $writeStream = $null
    $temporaryExists = $true
    try {
        $writeStream = [System.IO.File]::Open($temporaryPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $writeStream.Write($routeBytes, 0, $routeBytes.Length)
        $writeStream.Flush($true)
        $writeStream.Dispose()
        $writeStream = $null
        if ([System.IO.File]::Exists($routePath)) {
            $noBackupPath = [System.Management.Automation.Language.NullString]::Value
            [System.IO.File]::Replace($temporaryPath, $routePath, $noBackupPath)
        } else {
            [System.IO.File]::Move($temporaryPath, $routePath)
        }
        $temporaryExists = $false
    } finally {
        if ($null -ne $writeStream) {
            $writeStream.Dispose()
        }
        if ($temporaryExists -and [System.IO.File]::Exists($temporaryPath)) {
            try {
                [System.IO.File]::Delete($temporaryPath)
            } catch {
            }
        }
    }

    $finalExitCode = 0
} catch {
    [Console]::Error.WriteLine('ERROR: ' + $_.Exception.Message)
    $finalExitCode = 1
}

exit $finalExitCode
