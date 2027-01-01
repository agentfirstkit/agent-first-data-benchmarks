$ErrorActionPreference = 'Stop'

$script:JText = ''
$script:JPos = 0
$script:JLen = 0
$script:JStringValue = ''
$script:LastStringStartChar = 0
$script:LastStringEndChar = 0
$script:RootPrivateSeen = $false
$script:RootPrivateValid = $false
$script:RootVersionSeen = $false
$script:RootVersionValid = $false
$script:RootVersionStartChar = 0
$script:RootVersionEndChar = 0

function Skip-JsonWs {
    while ($script:JPos -lt $script:JLen) {
        $wsCode = [int]$script:JText[$script:JPos]
        if ($wsCode -eq 32 -or $wsCode -eq 9 -or $wsCode -eq 10 -or $wsCode -eq 13) {
            $script:JPos = $script:JPos + 1
        } else {
            return
        }
    }
}

function Read-JsonString {
    if ($script:JPos -ge $script:JLen -or [int]$script:JText[$script:JPos] -ne 34) {
        throw 'Expected JSON string'
    }
    $startCharIndex = $script:JPos
    $script:JPos = $script:JPos + 1
    $builder = New-Object System.Text.StringBuilder
    while ($script:JPos -lt $script:JLen) {
        $charCode = [int]$script:JText[$script:JPos]
        if ($charCode -eq 34) {
            $script:JPos = $script:JPos + 1
            $script:JStringValue = $builder.ToString()
            $script:LastStringStartChar = $startCharIndex
            $script:LastStringEndChar = $script:JPos
            return
        }
        if ($charCode -eq 92) {
            $script:JPos = $script:JPos + 1
            if ($script:JPos -ge $script:JLen) {
                throw 'Unterminated JSON escape'
            }
            $escapeCode = [int]$script:JText[$script:JPos]
            if ($escapeCode -eq 34) {
                $null = $builder.Append([char]34)
                $script:JPos = $script:JPos + 1
            } elseif ($escapeCode -eq 92) {
                $null = $builder.Append([char]92)
                $script:JPos = $script:JPos + 1
            } elseif ($escapeCode -eq 47) {
                $null = $builder.Append([char]47)
                $script:JPos = $script:JPos + 1
            } elseif ($escapeCode -eq 98) {
                $null = $builder.Append([char]8)
                $script:JPos = $script:JPos + 1
            } elseif ($escapeCode -eq 102) {
                $null = $builder.Append([char]12)
                $script:JPos = $script:JPos + 1
            } elseif ($escapeCode -eq 110) {
                $null = $builder.Append([char]10)
                $script:JPos = $script:JPos + 1
            } elseif ($escapeCode -eq 114) {
                $null = $builder.Append([char]13)
                $script:JPos = $script:JPos + 1
            } elseif ($escapeCode -eq 116) {
                $null = $builder.Append([char]9)
                $script:JPos = $script:JPos + 1
            } elseif ($escapeCode -eq 117) {
                $hexStart = $script:JPos + 1
                if ($hexStart + 4 -gt $script:JLen) {
                    throw 'Invalid unicode escape'
                }
                $unicodeValue = 0
                $hexOffset = 0
                while ($hexOffset -lt 4) {
                    $hexCode = [int]$script:JText[$hexStart + $hexOffset]
                    if ($hexCode -ge 48 -and $hexCode -le 57) {
                        $hexDigit = $hexCode - 48
                    } elseif ($hexCode -ge 65 -and $hexCode -le 70) {
                        $hexDigit = $hexCode - 55
                    } elseif ($hexCode -ge 97 -and $hexCode -le 102) {
                        $hexDigit = $hexCode - 87
                    } else {
                        throw 'Invalid unicode escape'
                    }
                    $unicodeValue = ($unicodeValue * 16) + $hexDigit
                    $hexOffset = $hexOffset + 1
                }
                $null = $builder.Append([char]$unicodeValue)
                $script:JPos = $hexStart + 4
            } else {
                throw 'Invalid JSON escape'
            }
        } elseif ($charCode -lt 32) {
            throw 'Unescaped control character in JSON string'
        } else {
            $null = $builder.Append($script:JText[$script:JPos])
            $script:JPos = $script:JPos + 1
        }
    }
    throw 'Unterminated JSON string'
}

function Read-JsonNumber {
    $numberPos = $script:JPos
    if ([int]$script:JText[$numberPos] -eq 45) {
        $numberPos = $numberPos + 1
        if ($numberPos -ge $script:JLen) {
            throw 'Invalid JSON number'
        }
    }

    $firstDigitCode = [int]$script:JText[$numberPos]
    if ($firstDigitCode -eq 48) {
        $numberPos = $numberPos + 1
    } elseif ($firstDigitCode -ge 49 -and $firstDigitCode -le 57) {
        $numberPos = $numberPos + 1
        while ($numberPos -lt $script:JLen) {
            $nextDigitCode = [int]$script:JText[$numberPos]
            if ($nextDigitCode -ge 48 -and $nextDigitCode -le 57) {
                $numberPos = $numberPos + 1
            } else {
                break
            }
        }
    } else {
        throw 'Invalid JSON number'
    }

    if ($numberPos -lt $script:JLen -and [int]$script:JText[$numberPos] -eq 46) {
        $numberPos = $numberPos + 1
        if ($numberPos -ge $script:JLen) {
            throw 'Invalid JSON number'
        }
        $fractionCode = [int]$script:JText[$numberPos]
        if ($fractionCode -lt 48 -or $fractionCode -gt 57) {
            throw 'Invalid JSON number'
        }
        while ($numberPos -lt $script:JLen) {
            $fractionCode = [int]$script:JText[$numberPos]
            if ($fractionCode -ge 48 -and $fractionCode -le 57) {
                $numberPos = $numberPos + 1
            } else {
                break
            }
        }
    }

    if ($numberPos -lt $script:JLen) {
        $exponentCode = [int]$script:JText[$numberPos]
        if ($exponentCode -eq 101 -or $exponentCode -eq 69) {
            $numberPos = $numberPos + 1
            if ($numberPos -lt $script:JLen) {
                $signCode = [int]$script:JText[$numberPos]
                if ($signCode -eq 43 -or $signCode -eq 45) {
                    $numberPos = $numberPos + 1
                }
            }
            if ($numberPos -ge $script:JLen) {
                throw 'Invalid JSON number'
            }
            $exponentDigitCode = [int]$script:JText[$numberPos]
            if ($exponentDigitCode -lt 48 -or $exponentDigitCode -gt 57) {
                throw 'Invalid JSON number'
            }
            while ($numberPos -lt $script:JLen) {
                $exponentDigitCode = [int]$script:JText[$numberPos]
                if ($exponentDigitCode -ge 48 -and $exponentDigitCode -le 57) {
                    $numberPos = $numberPos + 1
                } else {
                    break
                }
            }
        }
    }

    $script:JPos = $numberPos
}

function Read-JsonLiteral {
    param([string]$ExpectedLiteral)
    $literalLength = $ExpectedLiteral.Length
    if ($script:JPos + $literalLength -gt $script:JLen) {
        throw 'Invalid JSON literal'
    }
    $literalIndex = 0
    while ($literalIndex -lt $literalLength) {
        if ($script:JText[$script:JPos + $literalIndex] -cne $ExpectedLiteral[$literalIndex]) {
            throw 'Invalid JSON literal'
        }
        $literalIndex = $literalIndex + 1
    }
    $script:JPos = $script:JPos + $literalLength
}

function Read-JsonObject {
    param([bool]$IsTopLevel)

    $script:JPos = $script:JPos + 1
    Skip-JsonWs
    if ($script:JPos -lt $script:JLen -and [int]$script:JText[$script:JPos] -eq 125) {
        $script:JPos = $script:JPos + 1
        return
    }

    $seenKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)

    while ($true) {
        Skip-JsonWs
        if ($script:JPos -ge $script:JLen -or [int]$script:JText[$script:JPos] -ne 34) {
            throw 'Expected JSON object key'
        }
        $null = Read-JsonString
        $memberName = $script:JStringValue
        if (-not $seenKeys.Add($memberName)) {
            throw 'Duplicate JSON object key'
        }

        Skip-JsonWs
        if ($script:JPos -ge $script:JLen -or [int]$script:JText[$script:JPos] -ne 58) {
            throw 'Expected colon in JSON object'
        }
        $script:JPos = $script:JPos + 1

        $valueKind = Read-JsonValue
        if ($IsTopLevel) {
            if ($memberName -ceq 'private') {
                $script:RootPrivateSeen = $true
                if ($valueKind -ceq 'true') {
                    $script:RootPrivateValid = $true
                } else {
                    $script:RootPrivateValid = $false
                }
            } elseif ($memberName -ceq 'version') {
                $script:RootVersionSeen = $true
                if ($valueKind -ceq 'string') {
                    $script:RootVersionValid = $true
                    $script:RootVersionStartChar = $script:LastStringStartChar
                    $script:RootVersionEndChar = $script:LastStringEndChar
                } else {
                    $script:RootVersionValid = $false
                }
            }
        }

        Skip-JsonWs
        if ($script:JPos -ge $script:JLen) {
            throw 'Unterminated JSON object'
        }
        $separatorCode = [int]$script:JText[$script:JPos]
        if ($separatorCode -eq 44) {
            $script:JPos = $script:JPos + 1
            continue
        } elseif ($separatorCode -eq 125) {
            $script:JPos = $script:JPos + 1
            return
        } else {
            throw 'Expected comma or closing brace in JSON object'
        }
    }
}

function Read-JsonArray {
    $script:JPos = $script:JPos + 1
    Skip-JsonWs
    if ($script:JPos -lt $script:JLen -and [int]$script:JText[$script:JPos] -eq 93) {
        $script:JPos = $script:JPos + 1
        return
    }

    while ($true) {
        $null = Read-JsonValue
        Skip-JsonWs
        if ($script:JPos -ge $script:JLen) {
            throw 'Unterminated JSON array'
        }
        $separatorCode = [int]$script:JText[$script:JPos]
        if ($separatorCode -eq 44) {
            $script:JPos = $script:JPos + 1
            continue
        } elseif ($separatorCode -eq 93) {
            $script:JPos = $script:JPos + 1
            return
        } else {
            throw 'Expected comma or closing bracket in JSON array'
        }
    }
}

function Read-JsonValue {
    Skip-JsonWs
    if ($script:JPos -ge $script:JLen) {
        throw 'Expected JSON value'
    }
    $valueCode = [int]$script:JText[$script:JPos]
    if ($valueCode -eq 123) {
        $null = Read-JsonObject -IsTopLevel $false
        return 'object'
    } elseif ($valueCode -eq 91) {
        $null = Read-JsonArray
        return 'array'
    } elseif ($valueCode -eq 34) {
        $null = Read-JsonString
        return 'string'
    } elseif ($valueCode -eq 116) {
        $null = Read-JsonLiteral -ExpectedLiteral 'true'
        return 'true'
    } elseif ($valueCode -eq 102) {
        $null = Read-JsonLiteral -ExpectedLiteral 'false'
        return 'false'
    } elseif ($valueCode -eq 110) {
        $null = Read-JsonLiteral -ExpectedLiteral 'null'
        return 'null'
    } elseif ($valueCode -eq 45 -or ($valueCode -ge 48 -and $valueCode -le 57)) {
        $null = Read-JsonNumber
        return 'number'
    }
    throw 'Invalid JSON value'
}

$scriptStatus = 1
try {
    if ($args.Count -ne 2) {
        throw 'Expected two arguments: ROOT VERSION'
    }

    $rootArg = [string]$args[0]
    $versionArg = [string]$args[1]

    if ($rootArg.Length -eq 0) {
        throw 'ROOT must not be empty'
    }
    if ($versionArg -cnotmatch '\A[0-9]+(?:\.[0-9]+)+\z') {
        throw 'VERSION must be a dotted numeric version'
    }

    $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    if (-not [System.IO.Directory]::Exists($rootFull)) {
        throw 'ROOT must be an existing directory'
    }
    $rootInfo = New-Object System.IO.DirectoryInfo($rootFull)
    if (($rootInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link'
    }

    $packagePath = [System.IO.Path]::Combine($rootFull, 'package.json')
    if (-not [System.IO.File]::Exists($packagePath)) {
        throw 'package.json not found'
    }
    $packageInfo = New-Object System.IO.FileInfo($packagePath)
    if (-not $packageInfo.Exists) {
        throw 'package.json not found'
    }
    $packageAttributes = $packageInfo.Attributes
    if (($packageAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'package.json must not be a link'
    }
    if (($packageAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'package.json must be a regular file'
    }

    $originalBytes = [System.IO.File]::ReadAllBytes($packagePath)
    $bomLength = 0
    if ($originalBytes.Length -ge 3 -and $originalBytes[0] -eq 239 -and $originalBytes[1] -eq 187 -and $originalBytes[2] -eq 191) {
        $bomLength = 3
    }

    $utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)
    $jsonText = $utf8Strict.GetString($originalBytes, $bomLength, $originalBytes.Length - $bomLength)

    $script:JText = $jsonText
    $script:JPos = 0
    $script:JLen = $jsonText.Length
    $script:JStringValue = ''
    $script:LastStringStartChar = 0
    $script:LastStringEndChar = 0
    $script:RootPrivateSeen = $false
    $script:RootPrivateValid = $false
    $script:RootVersionSeen = $false
    $script:RootVersionValid = $false
    $script:RootVersionStartChar = 0
    $script:RootVersionEndChar = 0

    Skip-JsonWs
    if ($script:JPos -ge $script:JLen -or [int]$script:JText[$script:JPos] -ne 123) {
        throw 'Root JSON value must be an object'
    }
    $null = Read-JsonObject -IsTopLevel $true
    Skip-JsonWs
    if ($script:JPos -ne $script:JLen) {
        throw 'Trailing data after JSON value'
    }

    if (-not $script:RootPrivateSeen -or -not $script:RootPrivateValid) {
        throw 'package.json must have top-level private set to boolean true'
    }
    if (-not $script:RootVersionSeen -or -not $script:RootVersionValid) {
        throw 'package.json must have a top-level string version'
    }

    $versionByteStart = $bomLength + $utf8Strict.GetByteCount($jsonText, 0, $script:RootVersionStartChar)
    $versionByteEnd = $bomLength + $utf8Strict.GetByteCount($jsonText, 0, $script:RootVersionEndChar)

    $replacementText = '"' + $versionArg + '"'
    $replacementBytes = [System.Text.Encoding]::ASCII.GetBytes($replacementText)
    $removedCount = $versionByteEnd - $versionByteStart
    $newLength = ($originalBytes.Length - $removedCount) + $replacementBytes.Length
    $newBytes = [byte[]]::new([int]$newLength)

    [System.Buffer]::BlockCopy($originalBytes, 0, $newBytes, 0, $versionByteStart)
    [System.Buffer]::BlockCopy($replacementBytes, 0, $newBytes, $versionByteStart, $replacementBytes.Length)
    $tailLength = $originalBytes.Length - $versionByteEnd
    if ($tailLength -gt 0) {
        [System.Buffer]::BlockCopy($originalBytes, $versionByteEnd, $newBytes, $versionByteStart + $replacementBytes.Length, $tailLength)
    }

    [System.IO.File]::WriteAllBytes($packagePath, $newBytes)
    $scriptStatus = 0
} catch {
    [Console]::Error.WriteLine('Error: ' + $_.Exception.Message)
    $scriptStatus = 1
}

exit $scriptStatus
