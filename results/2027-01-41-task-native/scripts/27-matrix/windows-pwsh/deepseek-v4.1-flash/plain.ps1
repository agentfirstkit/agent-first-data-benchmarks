$ErrorActionPreference = 'Stop'

function Get-HexCodePoint {
    param([string]$hexText)
    $val = 0
    foreach ($ch in $hexText.ToCharArray()) {
        $code = [int]$ch
        $digit = -1
        if ($code -ge 48 -and $code -le 57) {
            $digit = $code - 48
        } elseif ($code -ge 65 -and $code -le 70) {
            $digit = $code - 55
        } elseif ($code -ge 97 -and $code -le 102) {
            $digit = $code - 87
        } else {
            throw 'invalid hexadecimal escape'
        }
        $val = $val * 16 + $digit
        if ($val -gt 0x10FFFF) {
            throw 'Unicode escape is too large'
        }
    }
    return $val
}

function Read-QuotedScalar {
    param(
        [string]$text,
        [int]$start
    )
    $n = $text.Length
    if ($start -lt 0 -or $start -ge $n) {
        throw 'missing quoted scalar'
    }
    $quoteCode = [int]$text[$start]
    $sb = [System.Text.StringBuilder]::new()

    if ($quoteCode -eq 39) {
        $i = $start + 1
        while ($i -lt $n) {
            $code = [int]$text[$i]
            if ($code -eq 39) {
                if ($i + 1 -lt $n -and [int]$text[$i + 1] -eq 39) {
                    [void]$sb.Append([char]39)
                    $i += 2
                } else {
                    return @{ EndIndex = $i; Decoded = $sb.ToString() }
                }
            } else {
                [void]$sb.Append($text[$i])
                $i++
            }
        }
        throw 'unterminated single-quoted scalar'
    }

    if ($quoteCode -eq 34) {
        $i = $start + 1
        while ($i -lt $n) {
            $code = [int]$text[$i]
            if ($code -eq 34) {
                return @{ EndIndex = $i; Decoded = $sb.ToString() }
            }
            if ($code -ne 92) {
                [void]$sb.Append($text[$i])
                $i++
                continue
            }

            if ($i + 1 -ge $n) {
                throw 'unterminated escape in double-quoted scalar'
            }
            $esc = [int]$text[$i + 1]
            $codePoint = -1
            if ($esc -eq 48) {
                $codePoint = 0
                $i += 2
            } elseif ($esc -eq 97) {
                $codePoint = 7
                $i += 2
            } elseif ($esc -eq 98) {
                $codePoint = 8
                $i += 2
            } elseif ($esc -eq 116) {
                $codePoint = 9
                $i += 2
            } elseif ($esc -eq 110) {
                $codePoint = 10
                $i += 2
            } elseif ($esc -eq 118) {
                $codePoint = 11
                $i += 2
            } elseif ($esc -eq 102) {
                $codePoint = 12
                $i += 2
            } elseif ($esc -eq 114) {
                $codePoint = 13
                $i += 2
            } elseif ($esc -eq 101) {
                $codePoint = 27
                $i += 2
            } elseif ($esc -eq 32) {
                $codePoint = 32
                $i += 2
            } elseif ($esc -eq 34) {
                $codePoint = 34
                $i += 2
            } elseif ($esc -eq 47) {
                $codePoint = 47
                $i += 2
            } elseif ($esc -eq 92) {
                $codePoint = 92
                $i += 2
            } elseif ($esc -eq 78) {
                $codePoint = 0x85
                $i += 2
            } elseif ($esc -eq 95) {
                $codePoint = 0xA0
                $i += 2
            } elseif ($esc -eq 76) {
                $codePoint = 0x2028
                $i += 2
            } elseif ($esc -eq 80) {
                $codePoint = 0x2029
                $i += 2
            } elseif ($esc -eq 120 -or $esc -eq 117 -or $esc -eq 85) {
                if ($esc -eq 120) {
                    $hexLen = 2
                } elseif ($esc -eq 117) {
                    $hexLen = 4
                } else {
                    $hexLen = 8
                }
                if ($i + 2 + $hexLen -gt $n) {
                    throw 'truncated Unicode escape'
                }
                $hexText = $text.Substring($i + 2, $hexLen)
                $codePoint = Get-HexCodePoint $hexText
                $i += 2 + $hexLen
            } else {
                throw 'unsupported escape sequence'
            }

            if ($codePoint -gt 0xFFFF) {
                [void]$sb.Append([char]::ConvertFromUtf32($codePoint))
            } elseif ($codePoint -ge 0xD800 -and $codePoint -le 0xDFFF) {
                throw 'invalid Unicode surrogate escape'
            } else {
                [void]$sb.Append([char]$codePoint)
            }
        }
        throw 'unterminated double-quoted scalar'
    }

    throw 'invalid quote'
}

function Assert-PlainScalar {
    param([string]$token)
    if ([string]::IsNullOrEmpty($token)) {
        throw 'empty plain scalar'
    }
    $n = $token.Length
    $c0 = [int]$token[0]

    if ($c0 -eq 42 -or $c0 -eq 38 -or $c0 -eq 33 -or $c0 -eq 123 -or
        $c0 -eq 125 -or $c0 -eq 91 -or $c0 -eq 93 -or $c0 -eq 44 -or
        $c0 -eq 35 -or $c0 -eq 124 -or $c0 -eq 62 -or $c0 -eq 64 -or
        $c0 -eq 96 -or $c0 -eq 37 -or $c0 -eq 39 -or $c0 -eq 34) {
        throw 'disallowed plain scalar indicator'
    }
    if ($c0 -eq 58) {
        throw 'disallowed colon at start of plain scalar'
    }
    if ($c0 -eq 63 -or $c0 -eq 45) {
        if ($n -eq 1) {
            throw 'disallowed mapping or sequence indicator'
        }
        $c1 = [int]$token[1]
        if ($c1 -eq 32 -or $c1 -eq 9) {
            throw 'disallowed mapping or sequence indicator'
        }
    }

    for ($i = 0; $i -lt $n; $i++) {
        $code = [int]$token[$i]
        if ($code -eq 58) {
            if ($i -eq $n - 1) {
                throw 'trailing colon in plain scalar'
            }
            $nextCode = [int]$token[$i + 1]
            if ($nextCode -eq 32 -or $nextCode -eq 9) {
                throw 'colon followed by whitespace in plain scalar'
            }
        }
        if ($code -eq 35 -and $i -gt 0) {
            $prevCode = [int]$token[$i - 1]
            if ($prevCode -eq 32 -or $prevCode -eq 9) {
                throw 'comment inside plain scalar'
            }
        }
    }
}

function Parse-MappingLine {
    param(
        [string]$lineText,
        [int]$indent
    )
    $n = $lineText.Length
    $keyDecoded = $null
    $colonPos = -1

    if ($indent -ge $n) {
        throw 'empty mapping line'
    }
    $firstCode = [int]$lineText[$indent]

    if ($firstCode -eq 39 -or $firstCode -eq 34) {
        $keyQuote = Read-QuotedScalar $lineText $indent
        $keyDecoded = $keyQuote['Decoded']
        $p = $keyQuote['EndIndex'] + 1
        while ($p -lt $n) {
            $wc = [int]$lineText[$p]
            if ($wc -eq 32 -or $wc -eq 9) {
                $p++
            } else {
                break
            }
        }
        if ($p -ge $n -or [int]$lineText[$p] -ne 58) {
            throw 'missing colon after quoted key'
        }
        if ($p + 1 -lt $n) {
            $afterColon = [int]$lineText[$p + 1]
            if ($afterColon -ne 32 -and $afterColon -ne 9) {
                throw 'colon must be followed by whitespace or end of line'
            }
        }
        $colonPos = $p
        if ([string]::IsNullOrEmpty($keyDecoded)) {
            throw 'empty quoted key'
        }
    } else {
        $p = $indent
        $foundColon = -1
        while ($p -lt $n) {
            $code = [int]$lineText[$p]
            if ($code -eq 35) {
                if ($p -gt $indent) {
                    $prevCode = [int]$lineText[$p - 1]
                    if ($prevCode -eq 32 -or $prevCode -eq 9) {
                        throw 'comment before mapping colon'
                    }
                }
            }
            if ($code -eq 58) {
                if ($p + 1 -ge $n) {
                    $foundColon = $p
                    break
                }
                $nextCode = [int]$lineText[$p + 1]
                if ($nextCode -eq 32 -or $nextCode -eq 9) {
                    $foundColon = $p
                    break
                }
            }
            $p++
        }
        if ($foundColon -lt 0) {
            throw 'missing mapping colon'
        }
        $colonPos = $foundColon
        $rawKey = $lineText.Substring($indent, $colonPos - $indent)
        $keyEnd = $rawKey.Length
        while ($keyEnd -gt 0) {
            $kc = [int]$rawKey[$keyEnd - 1]
            if ($kc -eq 32 -or $kc -eq 9) {
                $keyEnd--
            } else {
                break
            }
        }
        if ($keyEnd -le 0) {
            throw 'empty mapping key'
        }
        $keyDecoded = $rawKey.Substring(0, $keyEnd)
        Assert-PlainScalar $keyDecoded
    }

    if ($keyDecoded -ceq '<<') {
        throw 'merge keys and aliases are not allowed'
    }

    $vp = $colonPos + 1
    while ($vp -lt $n) {
        $vc0 = [int]$lineText[$vp]
        if ($vc0 -eq 32 -or $vc0 -eq 9) {
            $vp++
        } else {
            break
        }
    }

    if ($vp -ge $n) {
        return @{ Key = $keyDecoded; IsEmpty = $true; Quoted = $false; Raw = ''; Decoded = ''; TokenOffset = 0; TokenLength = 0 }
    }
    if ([int]$lineText[$vp] -eq 35) {
        return @{ Key = $keyDecoded; IsEmpty = $true; Quoted = $false; Raw = ''; Decoded = ''; TokenOffset = 0; TokenLength = 0 }
    }

    $valueFirstCode = [int]$lineText[$vp]
    if ($valueFirstCode -eq 39 -or $valueFirstCode -eq 34) {
        $valueQuote = Read-QuotedScalar $lineText $vp
        $closeIndex = $valueQuote['EndIndex']
        $after = $closeIndex + 1
        $spaceCount = 0
        while ($after -lt $n) {
            $ac = [int]$lineText[$after]
            if ($ac -eq 32 -or $ac -eq 9) {
                $after++
                $spaceCount++
            } else {
                break
            }
        }
        if ($after -lt $n) {
            if ([int]$lineText[$after] -ne 35) {
                throw 'unexpected content after quoted scalar'
            }
            if ($spaceCount -lt 1) {
                throw 'comment must be separated from quoted scalar by whitespace'
            }
        }
        $rawToken = $lineText.Substring($vp, $closeIndex - $vp + 1)
        return @{ Key = $keyDecoded; IsEmpty = $false; Quoted = $true; Raw = $rawToken; Decoded = $valueQuote['Decoded']; TokenOffset = $vp; TokenLength = $rawToken.Length }
    }

    $commentPos = -1
    for ($q = $vp + 1; $q -lt $n; $q++) {
        if ([int]$lineText[$q] -eq 35) {
            $prevCode = [int]$lineText[$q - 1]
            if ($prevCode -eq 32 -or $prevCode -eq 9) {
                $commentPos = $q
                break
            }
        }
    }
    $valEnd = $n
    if ($commentPos -ge 0) {
        $valEnd = $commentPos
    }
    while ($valEnd -gt $vp) {
        $lc = [int]$lineText[$valEnd - 1]
        if ($lc -eq 32 -or $lc -eq 9) {
            $valEnd--
        } else {
            break
        }
    }
    if ($valEnd -le $vp) {
        throw 'empty plain scalar'
    }
    $plainRaw = $lineText.Substring($vp, $valEnd - $vp)
    Assert-PlainScalar $plainRaw
    return @{ Key = $keyDecoded; IsEmpty = $false; Quoted = $false; Raw = $plainRaw; Decoded = $plainRaw; TokenOffset = $vp; TokenLength = $plainRaw.Length }
}

function Read-YamlTree {
    param(
        [string]$srcText,
        [int]$baseOffset
    )
    $len = $srcText.Length
    $scanPos = $baseOffset
    $frames = [System.Collections.ArrayList]::new()
    $rootMap = $null
    $hasContent = $false

    while ($scanPos -lt $len) {
        $lineStart = $scanPos
        $lineEnd = $scanPos
        while ($lineEnd -lt $len) {
            $cc = [int]$srcText[$lineEnd]
            if ($cc -eq 10 -or $cc -eq 13) {
                break
            }
            $lineEnd++
        }
        $newlineLen = 0
        if ($lineEnd -lt $len) {
            $nlCode = [int]$srcText[$lineEnd]
            if ($nlCode -eq 13) {
                if ($lineEnd + 1 -lt $len -and [int]$srcText[$lineEnd + 1] -eq 10) {
                    $newlineLen = 2
                } else {
                    throw 'bare carriage return is not supported'
                }
            } else {
                $newlineLen = 1
            }
        }

        $lineText = $srcText.Substring($lineStart, $lineEnd - $lineStart)
        $scanPos = $lineEnd + $newlineLen
        if ($lineText.Length -eq 0) {
            continue
        }

        for ($ci = 0; $ci -lt $lineText.Length; $ci++) {
            $chCode = [int]$lineText[$ci]
            if ($chCode -lt 32 -and $chCode -ne 9) {
                throw 'control character in YAML input'
            }
            if ($chCode -eq 0xFEFF) {
                throw 'unexpected byte order mark inside YAML input'
            }
        }

        $indent = 0
        while ($indent -lt $lineText.Length -and [int]$lineText[$indent] -eq 32) {
            $indent++
        }
        if ($indent -lt $lineText.Length -and [int]$lineText[$indent] -eq 9) {
            throw 'tab indentation is not allowed'
        }
        if ($indent -eq $lineText.Length) {
            continue
        }
        if ([int]$lineText[$indent] -eq 35) {
            continue
        }

        $entry = Parse-MappingLine $lineText $indent
        $frameTop = $null

        if (-not $hasContent) {
            $hasContent = $true
            $newMap = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
            $frameTop = @{ Indent = $indent; Map = $newMap; PendingKey = $null }
            [void]$frames.Add($frameTop)
            $rootMap = $newMap
        } else {
            $frameTop = $frames[$frames.Count - 1]
            if ($indent -lt $frameTop['Indent']) {
                while ($frames.Count -gt 1 -and $indent -lt $frames[$frames.Count - 1]['Indent']) {
                    [void]$frames.RemoveAt($frames.Count - 1)
                }
                $frameTop = $frames[$frames.Count - 1]
            }
            if ($indent -gt $frameTop['Indent']) {
                if ($null -eq $frameTop['PendingKey']) {
                    throw 'unexpected indentation or multiline scalar'
                }
                $parentKey = $frameTop['PendingKey']
                $childMap = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
                $frameTop['Map'][$parentKey] = $childMap
                $frameTop['PendingKey'] = $null
                $childFrame = @{ Indent = $indent; Map = $childMap; PendingKey = $null }
                [void]$frames.Add($childFrame)
                $frameTop = $childFrame
            } elseif ($indent -lt $frameTop['Indent']) {
                throw 'invalid indentation'
            } else {
                $frameTop['PendingKey'] = $null
            }
        }

        $curMap = $frameTop['Map']
        $entryKey = $entry['Key']
        if ($curMap.ContainsKey($entryKey)) {
            throw 'duplicate mapping key'
        }
        if ($entry['IsEmpty']) {
            $scalarNode = [pscustomobject]@{ Kind = 'empty'; Quoted = $false; Raw = ''; Decoded = ''; TokenStart = -1; TokenLength = 0 }
            $curMap[$entryKey] = $scalarNode
            $frameTop['PendingKey'] = $entryKey
        } else {
            $scalarNode = [pscustomobject]@{ Kind = 'scalar'; Quoted = [bool]$entry['Quoted']; Raw = [string]$entry['Raw']; Decoded = [string]$entry['Decoded']; TokenStart = ($lineStart + [int]$entry['TokenOffset']); TokenLength = [int]$entry['TokenLength'] }
            $curMap[$entryKey] = $scalarNode
            $frameTop['PendingKey'] = $null
        }
    }

    if (-not $hasContent) {
        throw 'empty YAML document'
    }
    return $rootMap
}

function Get-IntegerThreeReplacement {
    param([string]$raw)
    if ([string]::IsNullOrEmpty($raw)) {
        return $null
    }

    $sign = ''
    $rest = $raw
    $first = [int]$rest[0]
    if ($first -eq 43 -or $first -eq 45) {
        if ($first -eq 45) {
            return $null
        }
        $sign = '+'
        $rest = $rest.Substring(1)
    }
    if ($rest.Length -eq 0) {
        return $null
    }

    $base = 10
    $prefix = ''
    $digits = $rest
    if ($rest.Length -ge 2 -and [int]$rest[0] -eq 48) {
        $second = [int]$rest[1]
        if ($second -eq 120 -or $second -eq 88) {
            $base = 16
            $prefix = $rest.Substring(0, 2)
            $digits = $rest.Substring(2)
        } elseif ($second -eq 111 -or $second -eq 79) {
            $base = 8
            $prefix = $rest.Substring(0, 2)
            $digits = $rest.Substring(2)
        } elseif ($second -eq 98 -or $second -eq 66) {
            $base = 2
            $prefix = $rest.Substring(0, 2)
            $digits = $rest.Substring(2)
        }
    }
    if ($digits.Length -eq 0) {
        return $null
    }

    foreach ($ch in $digits.ToCharArray()) {
        $code = [int]$ch
        if ($base -eq 2) {
            if ($code -ne 48 -and $code -ne 49) {
                return $null
            }
        } elseif ($base -eq 8) {
            if ($code -lt 48 -or $code -gt 55) {
                return $null
            }
        } elseif ($base -eq 10) {
            if ($code -lt 48 -or $code -gt 57) {
                return $null
            }
        } else {
            $isHex = ($code -ge 48 -and $code -le 57) -or ($code -ge 65 -and $code -le 70) -or ($code -ge 97 -and $code -le 102)
            if (-not $isHex) {
                return $null
            }
        }
    }

    $trimmed = $digits.TrimStart('0')
    $newDigits = $null
    if ($base -eq 2) {
        if ($trimmed -cne '10') {
            return $null
        }
        $newDigits = $digits.Substring(0, $digits.Length - 1) + '1'
    } else {
        if ($trimmed -cne '2') {
            return $null
        }
        $newDigits = $digits.Substring(0, $digits.Length - 1) + '3'
    }
    return $sign + $prefix + $newDigits
}

try {
    if ($args.Count -ne 1) {
        throw 'expected exactly one positional argument ROOT'
    }
    $rootArg = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArg)) {
        throw 'ROOT must not be empty'
    }

    if (-not [System.IO.Directory]::Exists($rootArg)) {
        throw 'ROOT is not an existing directory'
    }
    $rootAttrs = [System.IO.File]::GetAttributes($rootArg)
    if (($rootAttrs -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT is not a directory'
    }
    if (($rootAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link or reparse point'
    }

    $buildPath = [System.IO.Path]::Combine($rootArg, 'build.yaml')
    if (-not [System.IO.File]::Exists($buildPath)) {
        throw 'build.yaml is missing'
    }
    $buildAttrs = [System.IO.File]::GetAttributes($buildPath)
    if (($buildAttrs -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'build.yaml is not a regular file'
    }
    if (($buildAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'build.yaml must not be a link or reparse point'
    }

    $originalBytes = [System.IO.File]::ReadAllBytes($buildPath)
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $srcText = $strictUtf8.GetString($originalBytes)

    $baseOffset = 0
    if ($srcText.Length -gt 0 -and [int]$srcText[0] -eq 0xFEFF) {
        $baseOffset = 1
    }

    $rootNode = Read-YamlTree $srcText $baseOffset
    $pathKeys = @('jobs', 'test', 'strategy', 'matrix', 'retry')
    $currentNode = $rootNode
    foreach ($pathKey in $pathKeys) {
        if (-not ($currentNode -is [System.Collections.Generic.Dictionary[string,object]])) {
            throw 'target path does not traverse mappings'
        }
        if (-not $currentNode.ContainsKey($pathKey)) {
            throw 'target path key is missing'
        }
        $currentNode = $currentNode[$pathKey]
    }

    if ($currentNode -is [System.Collections.Generic.Dictionary[string,object]]) {
        throw 'target retry value is a mapping, not an integer'
    }
    if ($null -eq $currentNode -or $currentNode.Kind -ne 'scalar') {
        throw 'target retry value is missing'
    }
    if ($currentNode.Quoted) {
        throw 'target retry value is a quoted string, not an integer'
    }

    $replacementToken = Get-IntegerThreeReplacement ([string]$currentNode.Raw)
    if ($null -eq $replacementToken) {
        throw 'target retry value is not the integer 2'
    }

    $tokenStart = [int]$currentNode.TokenStart
    $tokenLength = [int]$currentNode.TokenLength
    if ($tokenStart -lt 0 -or $tokenLength -le 0 -or ($tokenStart + $tokenLength) -gt $srcText.Length) {
        throw 'invalid internal scalar position'
    }
    $checkRaw = $srcText.Substring($tokenStart, $tokenLength)
    if ($checkRaw -cne [string]$currentNode.Raw) {
        throw 'internal scalar position mismatch'
    }

    $newText = $srcText.Substring(0, $tokenStart) + $replacementToken + $srcText.Substring($tokenStart + $tokenLength)
    $newBytes = $strictUtf8.GetBytes($newText)
    [System.IO.File]::WriteAllBytes($buildPath, $newBytes)
    exit 0
} catch {
    $message = $_.Exception.Message
    if ([string]::IsNullOrEmpty($message)) {
        $message = 'invalid input'
    }
    [Console]::Error.WriteLine('Error: ' + $message)
    exit 1
}
