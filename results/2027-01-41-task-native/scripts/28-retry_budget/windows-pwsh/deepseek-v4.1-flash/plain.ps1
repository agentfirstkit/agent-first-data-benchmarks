function Skip-JsonWhitespace {
    param([byte[]]$Data, [ref]$Position)
    $idx = $Position.Value
    $limit = $Data.Length
    while ($idx -lt $limit) {
        $current = $Data[$idx]
        if ($current -eq 32 -or $current -eq 9 -or $current -eq 10 -or $current -eq 13) {
            $idx = $idx + 1
        } else {
            break
        }
    }
    $Position.Value = $idx
}

function Read-JsonStringDecoded {
    param([byte[]]$Data, [ref]$Position)
    $idx = $Position.Value
    $limit = $Data.Length
    if ($idx -ge $limit -or $Data[$idx] -ne 34) {
        throw 'invalid string'
    }
    $idx = $idx + 1
    $builder = New-Object System.Text.StringBuilder
    while ($idx -lt $limit) {
        $current = $Data[$idx]
        if ($current -eq 34) {
            $idx = $idx + 1
            $Position.Value = $idx
            return $builder.ToString()
        }
        if ($current -eq 92) {
            $idx = $idx + 1
            if ($idx -ge $limit) {
                throw 'invalid escape'
            }
            $esc = $Data[$idx]
            $idx = $idx + 1
            if ($esc -eq 34) {
                [void]$builder.Append([char]34)
            } elseif ($esc -eq 92) {
                [void]$builder.Append([char]92)
            } elseif ($esc -eq 47) {
                [void]$builder.Append([char]47)
            } elseif ($esc -eq 98) {
                [void]$builder.Append([char]8)
            } elseif ($esc -eq 102) {
                [void]$builder.Append([char]12)
            } elseif ($esc -eq 110) {
                [void]$builder.Append([char]10)
            } elseif ($esc -eq 114) {
                [void]$builder.Append([char]13)
            } elseif ($esc -eq 116) {
                [void]$builder.Append([char]9)
            } elseif ($esc -eq 117) {
                $code = 0
                $count = 0
                while ($count -lt 4) {
                    if ($idx -ge $limit) {
                        throw 'short unicode escape'
                    }
                    $hex = $Data[$idx]
                    $digit = -1
                    if ($hex -ge 48 -and $hex -le 57) {
                        $digit = $hex - 48
                    } elseif ($hex -ge 65 -and $hex -le 70) {
                        $digit = $hex - 55
                    } elseif ($hex -ge 97 -and $hex -le 102) {
                        $digit = $hex - 87
                    } else {
                        throw 'bad unicode escape'
                    }
                    $code = ($code * 16) + $digit
                    $idx = $idx + 1
                    $count = $count + 1
                }
                [void]$builder.Append([char]$code)
            } else {
                throw 'bad escape'
            }
            continue
        }
        if ($current -lt 32 -or $current -ge 128) {
            throw 'invalid string character'
        }
        [void]$builder.Append([char]$current)
        $idx = $idx + 1
    }
    throw 'unterminated string'
}

function Test-AsciiIdentifier {
    param([string]$Name)
    if ([string]::IsNullOrEmpty($Name)) {
        return $false
    }
    $chars = $Name.ToCharArray()
    $first = [int]$chars[0]
    $firstOk = (($first -ge 65 -and $first -le 90) -or ($first -ge 97 -and $first -le 122) -or ($first -eq 95))
    if (-not $firstOk) {
        return $false
    }
    $i = 1
    while ($i -lt $chars.Length) {
        $c = [int]$chars[$i]
        $ok = (($c -ge 65 -and $c -le 90) -or ($c -ge 97 -and $c -le 122) -or ($c -ge 48 -and $c -le 57) -or ($c -eq 95))
        if (-not $ok) {
            return $false
        }
        $i = $i + 1
    }
    return $true
}

function Read-JsonNumber {
    param([byte[]]$Data, [ref]$Position)
    $idx = $Position.Value
    $limit = $Data.Length
    if ($idx -lt $limit -and $Data[$idx] -eq 45) {
        $idx = $idx + 1
    }
    if ($idx -ge $limit) {
        throw 'bad number'
    }
    $current = $Data[$idx]
    if ($current -eq 48) {
        $idx = $idx + 1
    } elseif ($current -ge 49 -and $current -le 57) {
        $idx = $idx + 1
        while ($idx -lt $limit) {
            $digitByte = $Data[$idx]
            if ($digitByte -ge 48 -and $digitByte -le 57) {
                $idx = $idx + 1
            } else {
                break
            }
        }
    } else {
        throw 'bad number'
    }
    $isInteger = $true
    if ($idx -lt $limit -and $Data[$idx] -eq 46) {
        $isInteger = $false
        $idx = $idx + 1
        $fractionDigits = 0
        while ($idx -lt $limit) {
            $digitByte = $Data[$idx]
            if ($digitByte -ge 48 -and $digitByte -le 57) {
                $idx = $idx + 1
                $fractionDigits = $fractionDigits + 1
            } else {
                break
            }
        }
        if ($fractionDigits -eq 0) {
            throw 'bad fraction'
        }
    }
    if ($idx -lt $limit) {
        $expByte = $Data[$idx]
        if ($expByte -eq 101 -or $expByte -eq 69) {
            $isInteger = $false
            $idx = $idx + 1
            if ($idx -lt $limit) {
                $signByte = $Data[$idx]
                if ($signByte -eq 43 -or $signByte -eq 45) {
                    $idx = $idx + 1
                }
            }
            $exponentDigits = 0
            while ($idx -lt $limit) {
                $digitByte = $Data[$idx]
                if ($digitByte -ge 48 -and $digitByte -le 57) {
                    $idx = $idx + 1
                    $exponentDigits = $exponentDigits + 1
                } else {
                    break
                }
            }
            if ($exponentDigits -eq 0) {
                throw 'bad exponent'
            }
        }
    }
    $Position.Value = $idx
    return $isInteger
}

function Read-JsonValue {
    param([byte[]]$Data, [ref]$Position)
    $idx = $Position.Value
    $limit = $Data.Length
    if ($idx -ge $limit) {
        throw 'missing value'
    }
    $firstByte = $Data[$idx]
    if ($firstByte -eq 116) {
        if (($idx + 4) -gt $limit -or $Data[$idx + 1] -ne 114 -or $Data[$idx + 2] -ne 117 -or $Data[$idx + 3] -ne 101) {
            throw 'bad true'
        }
        $idx = $idx + 4
        $Position.Value = $idx
        return @{ Kind = 'boolean'; Bool = $true; IsInteger = $false }
    }
    if ($firstByte -eq 102) {
        if (($idx + 5) -gt $limit -or $Data[$idx + 1] -ne 97 -or $Data[$idx + 2] -ne 108 -or $Data[$idx + 3] -ne 115 -or $Data[$idx + 4] -ne 101) {
            throw 'bad false'
        }
        $idx = $idx + 5
        $Position.Value = $idx
        return @{ Kind = 'boolean'; Bool = $false; IsInteger = $false }
    }
    if ($firstByte -eq 110) {
        if (($idx + 4) -gt $limit -or $Data[$idx + 1] -ne 117 -or $Data[$idx + 2] -ne 108 -or $Data[$idx + 3] -ne 108) {
            throw 'bad null'
        }
        $idx = $idx + 4
        $Position.Value = $idx
        return @{ Kind = 'null'; Bool = $false; IsInteger = $false }
    }
    if ($firstByte -eq 34) {
        $textValue = Read-JsonStringDecoded -Data $Data -Position ([ref]$idx)
        $Position.Value = $idx
        return @{ Kind = 'string'; Bool = $false; IsInteger = $false }
    }
    if ($firstByte -eq 45 -or ($firstByte -ge 48 -and $firstByte -le 57)) {
        $intFlag = Read-JsonNumber -Data $Data -Position ([ref]$idx)
        $Position.Value = $idx
        if ($intFlag) {
            return @{ Kind = 'integer'; Bool = $false; IsInteger = $true }
        }
        return @{ Kind = 'number'; Bool = $false; IsInteger = $false }
    }
    if ($firstByte -eq 91) {
        $idx = $idx + 1
        Skip-JsonWhitespace -Data $Data -Position ([ref]$idx)
        if ($idx -ge $limit) {
            throw 'unterminated array'
        }
        if ($Data[$idx] -eq 93) {
            $idx = $idx + 1
            $Position.Value = $idx
            return @{ Kind = 'array'; Bool = $false; IsInteger = $false }
        }
        while ($true) {
            $unusedChild = Read-JsonValue -Data $Data -Position ([ref]$idx)
            Skip-JsonWhitespace -Data $Data -Position ([ref]$idx)
            if ($idx -ge $limit) {
                throw 'unterminated array'
            }
            $sep = $Data[$idx]
            if ($sep -eq 44) {
                $idx = $idx + 1
                Skip-JsonWhitespace -Data $Data -Position ([ref]$idx)
                if ($idx -ge $limit -or $Data[$idx] -eq 93) {
                    throw 'trailing array comma'
                }
                continue
            }
            if ($sep -eq 93) {
                $idx = $idx + 1
                $Position.Value = $idx
                return @{ Kind = 'array'; Bool = $false; IsInteger = $false }
            }
            throw 'array delimiter'
        }
    }
    if ($firstByte -eq 123) {
        $idx = $idx + 1
        Skip-JsonWhitespace -Data $Data -Position ([ref]$idx)
        if ($idx -ge $limit) {
            throw 'unterminated object'
        }
        if ($Data[$idx] -eq 125) {
            $idx = $idx + 1
            $Position.Value = $idx
            return @{ Kind = 'object'; Bool = $false; IsInteger = $false }
        }
        while ($true) {
            Skip-JsonWhitespace -Data $Data -Position ([ref]$idx)
            if ($idx -ge $limit -or $Data[$idx] -ne 34) {
                throw 'nested key expected'
            }
            $nestedKey = Read-JsonStringDecoded -Data $Data -Position ([ref]$idx)
            Skip-JsonWhitespace -Data $Data -Position ([ref]$idx)
            if ($idx -ge $limit -or $Data[$idx] -ne 58) {
                throw 'nested colon expected'
            }
            $idx = $idx + 1
            Skip-JsonWhitespace -Data $Data -Position ([ref]$idx)
            $unusedNestedValue = Read-JsonValue -Data $Data -Position ([ref]$idx)
            Skip-JsonWhitespace -Data $Data -Position ([ref]$idx)
            if ($idx -ge $limit) {
                throw 'unterminated object'
            }
            $sep = $Data[$idx]
            if ($sep -eq 44) {
                $idx = $idx + 1
                Skip-JsonWhitespace -Data $Data -Position ([ref]$idx)
                if ($idx -ge $limit -or $Data[$idx] -eq 125) {
                    throw 'trailing object comma'
                }
                continue
            }
            if ($sep -eq 125) {
                $idx = $idx + 1
                $Position.Value = $idx
                return @{ Kind = 'object'; Bool = $false; IsInteger = $false }
            }
            throw 'object delimiter'
        }
    }
    throw 'invalid value'
}

try {
    $scriptArguments = @($args)
    if ($scriptArguments.Count -ne 1) {
        throw 'argument count'
    }
    $rootArgument = [string]$scriptArguments[0]
    if ([string]::IsNullOrEmpty($rootArgument)) {
        throw 'empty root'
    }
    if (-not [System.IO.Directory]::Exists($rootArgument)) {
        throw 'root not directory'
    }
    $workerPath = [System.IO.Path]::Combine($rootArgument, 'worker.json')
    if (-not [System.IO.File]::Exists($workerPath)) {
        throw 'worker missing'
    }

    $data = [System.IO.File]::ReadAllBytes($workerPath)
    $limit = $data.Length
    $pos = 0
    if ($limit -ge 3 -and $data[0] -eq 239 -and $data[1] -eq 187 -and $data[2] -eq 191) {
        $pos = 3
    }
    Skip-JsonWhitespace -Data $data -Position ([ref]$pos)
    if ($pos -ge $limit -or $data[$pos] -ne 123) {
        throw 'top-level object expected'
    }
    $pos = $pos + 1
    Skip-JsonWhitespace -Data $data -Position ([ref]$pos)
    if ($pos -ge $limit) {
        throw 'unterminated top object'
    }

    $seenKeys = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([System.StringComparer]::Ordinal)
    $activePresent = $false
    $activeValue = $false
    $attemptsPresent = $false
    $attemptsIsInteger = $false
    $attemptsIsSix = $false
    $attemptsStart = -1
    $attemptsEnd = -1

    if ($data[$pos] -eq 125) {
        $pos = $pos + 1
    } else {
        while ($true) {
            Skip-JsonWhitespace -Data $data -Position ([ref]$pos)
            if ($pos -ge $limit -or $data[$pos] -ne 34) {
                throw 'key expected'
            }
            $keyText = Read-JsonStringDecoded -Data $data -Position ([ref]$pos)
            if (-not (Test-AsciiIdentifier -Name $keyText)) {
                throw 'invalid key'
            }
            if (-not ($seenKeys.Add($keyText))) {
                throw 'duplicate key'
            }

            Skip-JsonWhitespace -Data $data -Position ([ref]$pos)
            if ($pos -ge $limit -or $data[$pos] -ne 58) {
                throw 'colon expected'
            }
            $pos = $pos + 1
            Skip-JsonWhitespace -Data $data -Position ([ref]$pos)
            if ($pos -ge $limit) {
                throw 'value expected'
            }

            $valueStart = $pos
            $valueInfo = Read-JsonValue -Data $data -Position ([ref]$pos)
            $valueEnd = $pos

            if ([string]::Equals($keyText, 'active', [System.StringComparison]::Ordinal)) {
                if ($valueInfo.Kind -ne 'boolean') {
                    throw 'active not boolean'
                }
                $activePresent = $true
                $activeValue = [bool]$valueInfo.Bool
            } elseif ([string]::Equals($keyText, 'attempts', [System.StringComparison]::Ordinal)) {
                $attemptsPresent = $true
                $attemptsIsInteger = [bool]$valueInfo.IsInteger
                $attemptsStart = $valueStart
                $attemptsEnd = $valueEnd
                if ($valueInfo.Kind -eq 'integer' -and (($valueEnd - $valueStart) -eq 1) -and ($data[$valueStart] -eq 54)) {
                    $attemptsIsSix = $true
                } else {
                    $attemptsIsSix = $false
                }
            } else {
                if ($valueInfo.Kind -eq 'object' -or $valueInfo.Kind -eq 'array') {
                    throw 'nested value'
                }
            }

            Skip-JsonWhitespace -Data $data -Position ([ref]$pos)
            if ($pos -ge $limit) {
                throw 'unterminated top object'
            }
            $delimiter = $data[$pos]
            if ($delimiter -eq 44) {
                $pos = $pos + 1
                Skip-JsonWhitespace -Data $data -Position ([ref]$pos)
                if ($pos -ge $limit -or $data[$pos] -eq 125) {
                    throw 'trailing top comma'
                }
                continue
            }
            if ($delimiter -eq 125) {
                $pos = $pos + 1
                break
            }
            throw 'top delimiter expected'
        }
    }

    Skip-JsonWhitespace -Data $data -Position ([ref]$pos)
    if ($pos -ne $limit) {
        throw 'trailing content'
    }

    if (-not $activePresent) {
        throw 'active missing'
    }

    if ($activeValue) {
        if (-not $attemptsPresent) {
            throw 'attempts missing'
        }
        if (-not $attemptsIsInteger) {
            throw 'attempts not integer'
        }
        if (-not $attemptsIsSix) {
            $removedCount = $attemptsEnd - $attemptsStart
            $newLength = $data.Length - $removedCount + 1
            $outputBytes = New-Object 'System.Byte[]' -ArgumentList $newLength
            if ($attemptsStart -gt 0) {
                [System.Array]::Copy($data, 0, $outputBytes, 0, $attemptsStart)
            }
            $outputBytes[$attemptsStart] = 54
            $suffixStart = $attemptsEnd
            $suffixLength = $data.Length - $suffixStart
            if ($suffixLength -gt 0) {
                [System.Array]::Copy($data, $suffixStart, $outputBytes, $attemptsStart + 1, $suffixLength)
            }
            [System.IO.File]::WriteAllBytes($workerPath, $outputBytes)
        }
    }
} catch {
    exit 1
}
exit 0
