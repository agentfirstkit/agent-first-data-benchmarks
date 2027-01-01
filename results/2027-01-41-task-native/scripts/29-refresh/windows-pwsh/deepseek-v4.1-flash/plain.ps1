class StrictJsonParser {
    [string] $Text
    [int] $Pos
    [int] $Len

    StrictJsonParser([string]$text) {
        $this.Text = $text
        $this.Pos = 0
        $this.Len = $text.Length
    }

    [void] SkipWs() {
        while ($this.Pos -lt $this.Len) {
            $code = [int]$this.Text[$this.Pos]
            if ($code -eq 32 -or $code -eq 9 -or $code -eq 10 -or $code -eq 13) {
                $this.Pos += 1
            } else {
                break
            }
        }
    }

    [object] ParseDocument() {
        $this.SkipWs()
        if ($this.Pos -ge $this.Len) { throw 'Empty JSON input' }
        $result = $this.ParseValue()
        $this.SkipWs()
        if ($this.Pos -ne $this.Len) { throw 'Trailing content after JSON value' }
        return $result
    }

    [object] ParseValue() {
        if ($this.Pos -ge $this.Len) { throw 'Unexpected end of JSON input' }
        $code = [int]$this.Text[$this.Pos]
        if ($code -eq 123) { return $this.ParseObject() }
        if ($code -eq 91) { return $this.ParseArray() }
        if ($code -eq 34) { return $this.ParseString() }
        if ($code -eq 116) { return $this.ParseLiteral('true', $true) }
        if ($code -eq 102) { return $this.ParseLiteral('false', $false) }
        if ($code -eq 110) { return $this.ParseLiteral('null', $null) }
        if ($code -eq 45 -or ($code -ge 48 -and $code -le 57)) { return $this.ParseNumber() }
        throw 'Invalid JSON value'
    }

    [object] ParseLiteral([string]$word, [object]$val) {
        if (($this.Pos + $word.Length) -gt $this.Len) { throw 'Invalid JSON literal' }
        if (-not [string]::Equals($this.Text.Substring($this.Pos, $word.Length), $word, [System.StringComparison]::Ordinal)) {
            throw 'Invalid JSON literal'
        }
        $this.Pos += $word.Length
        return $val
    }

    [object] ParseNumber() {
        $start = $this.Pos
        if ([int]$this.Text[$this.Pos] -eq 45) {
            $this.Pos += 1
            if ($this.Pos -ge $this.Len) { throw 'Invalid JSON number' }
        }
        $code = [int]$this.Text[$this.Pos]
        if ($code -eq 48) {
            $this.Pos += 1
        } elseif ($code -ge 49 -and $code -le 57) {
            $this.Pos += 1
            while ($this.Pos -lt $this.Len) {
                $d = [int]$this.Text[$this.Pos]
                if ($d -ge 48 -and $d -le 57) { $this.Pos += 1 } else { break }
            }
        } else {
            throw 'Invalid JSON number'
        }
        if ($this.Pos -lt $this.Len -and [int]$this.Text[$this.Pos] -eq 46) {
            $this.Pos += 1
            if ($this.Pos -ge $this.Len) { throw 'Invalid JSON number' }
            $d = [int]$this.Text[$this.Pos]
            if ($d -lt 48 -or $d -gt 57) { throw 'Invalid JSON number' }
            while ($this.Pos -lt $this.Len) {
                $d = [int]$this.Text[$this.Pos]
                if ($d -ge 48 -and $d -le 57) { $this.Pos += 1 } else { break }
            }
        }
        if ($this.Pos -lt $this.Len) {
            $e = [int]$this.Text[$this.Pos]
            if ($e -eq 101 -or $e -eq 69) {
                $this.Pos += 1
                if ($this.Pos -lt $this.Len) {
                    $s = [int]$this.Text[$this.Pos]
                    if ($s -eq 43 -or $s -eq 45) { $this.Pos += 1 }
                }
                if ($this.Pos -ge $this.Len) { throw 'Invalid JSON number' }
                $d = [int]$this.Text[$this.Pos]
                if ($d -lt 48 -or $d -gt 57) { throw 'Invalid JSON number' }
                while ($this.Pos -lt $this.Len) {
                    $d = [int]$this.Text[$this.Pos]
                    if ($d -ge 48 -and $d -le 57) { $this.Pos += 1 } else { break }
                }
            }
        }
        return (New-Object System.Object)
    }

    [string] ParseString() {
        $this.Pos += 1
        $sb = New-Object System.Text.StringBuilder
        while ($this.Pos -lt $this.Len) {
            $ch = $this.Text[$this.Pos]
            $code = [int]$ch
            if ($code -eq 34) {
                $this.Pos += 1
                return $sb.ToString()
            }
            if ($code -eq 92) {
                $this.Pos += 1
                if ($this.Pos -ge $this.Len) { throw 'Unterminated JSON escape' }
                $esc = [int]$this.Text[$this.Pos]
                $this.Pos += 1
                if ($esc -eq 34) { [void]$sb.Append([char]34) }
                elseif ($esc -eq 92) { [void]$sb.Append([char]92) }
                elseif ($esc -eq 47) { [void]$sb.Append([char]47) }
                elseif ($esc -eq 98) { [void]$sb.Append([char]8) }
                elseif ($esc -eq 102) { [void]$sb.Append([char]12) }
                elseif ($esc -eq 110) { [void]$sb.Append([char]10) }
                elseif ($esc -eq 114) { [void]$sb.Append([char]13) }
                elseif ($esc -eq 116) { [void]$sb.Append([char]9) }
                elseif ($esc -eq 117) {
                    if (($this.Pos + 4) -gt $this.Len) { throw 'Invalid JSON unicode escape' }
                    $hex = $this.Text.Substring($this.Pos, 4)
                    $val = 0
                    for ($h = 0; $h -lt 4; $h += 1) {
                        $hc = [int]$hex[$h]
                        if ($hc -ge 48 -and $hc -le 57) { $digit = $hc - 48 }
                        elseif ($hc -ge 65 -and $hc -le 70) { $digit = $hc - 55 }
                        elseif ($hc -ge 97 -and $hc -le 102) { $digit = $hc - 87 }
                        else { throw 'Invalid JSON unicode escape' }
                        $val = ($val * 16) + $digit
                    }
                    $this.Pos += 4
                    [void]$sb.Append([char]$val)
                } else {
                    throw 'Invalid JSON escape'
                }
            } elseif ($code -lt 32) {
                throw 'Unescaped control character in JSON string'
            } else {
                [void]$sb.Append($ch)
                $this.Pos += 1
            }
        }
        throw 'Unterminated JSON string'
    }

    [object] ParseObject() {
        $this.Pos += 1
        $dict = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)
        $this.SkipWs()
        if ($this.Pos -ge $this.Len) { throw 'Unterminated JSON object' }
        if ([int]$this.Text[$this.Pos] -eq 125) {
            $this.Pos += 1
            return $dict
        }
        while ($true) {
            $this.SkipWs()
            if ($this.Pos -ge $this.Len -or [int]$this.Text[$this.Pos] -ne 34) { throw 'Invalid JSON object key' }
            $key = $this.ParseString()
            $this.SkipWs()
            if ($this.Pos -ge $this.Len -or [int]$this.Text[$this.Pos] -ne 58) { throw 'Missing colon in JSON object' }
            $this.Pos += 1
            $this.SkipWs()
            if ($this.Pos -ge $this.Len) { throw 'Missing JSON object value' }
            $val = $this.ParseValue()
            if ($dict.ContainsKey($key)) { throw 'Duplicate JSON object key' }
            $dict.Add($key, $val)
            $this.SkipWs()
            if ($this.Pos -ge $this.Len) { throw 'Unterminated JSON object' }
            $sep = [int]$this.Text[$this.Pos]
            if ($sep -eq 44) {
                $this.Pos += 1
            } elseif ($sep -eq 125) {
                $this.Pos += 1
                return $dict
            } else {
                throw 'Invalid JSON object separator'
            }
        }
        throw 'Unreachable'
    }

    [object] ParseArray() {
        $this.Pos += 1
        $list = New-Object System.Collections.ArrayList
        $this.SkipWs()
        if ($this.Pos -ge $this.Len) { throw 'Unterminated JSON array' }
        if ([int]$this.Text[$this.Pos] -eq 93) {
            $this.Pos += 1
            return $list
        }
        while ($true) {
            $this.SkipWs()
            if ($this.Pos -ge $this.Len) { throw 'Unterminated JSON array' }
            $val = $this.ParseValue()
            [void]$list.Add($val)
            $this.SkipWs()
            if ($this.Pos -ge $this.Len) { throw 'Unterminated JSON array' }
            $sep = [int]$this.Text[$this.Pos]
            if ($sep -eq 44) {
                $this.Pos += 1
            } elseif ($sep -eq 93) {
                $this.Pos += 1
                return $list
            } else {
                throw 'Invalid JSON array separator'
            }
        }
        throw 'Unreachable'
    }
}

class ScalarSorter {
    static [int] Compare([string]$left, [string]$right) {
        $li = 0
        $ri = 0
        $llen = $left.Length
        $rlen = $right.Length
        while ($li -lt $llen -and $ri -lt $rlen) {
            $lc = [int]$left[$li]
            $lval = $lc
            $ladv = 1
            if ($lc -ge 55296 -and $lc -le 56319 -and (($li + 1) -lt $llen)) {
                $lc2 = [int]$left[$li + 1]
                if ($lc2 -ge 56320 -and $lc2 -le 57343) {
                    $lval = 65536 + (($lc - 55296) * 1024) + ($lc2 - 56320)
                    $ladv = 2
                }
            }
            $rc = [int]$right[$ri]
            $rval = $rc
            $radv = 1
            if ($rc -ge 55296 -and $rc -le 56319 -and (($ri + 1) -lt $rlen)) {
                $rc2 = [int]$right[$ri + 1]
                if ($rc2 -ge 56320 -and $rc2 -le 57343) {
                    $rval = 65536 + (($rc - 55296) * 1024) + ($rc2 - 56320)
                    $radv = 2
                }
            }
            if ($lval -lt $rval) { return -1 }
            if ($lval -gt $rval) { return 1 }
            $li += $ladv
            $ri += $radv
        }
        if ($li -lt $llen) { return 1 }
        if ($ri -lt $rlen) { return -1 }
        return 0
    }

    static [System.Collections.ArrayList] Sort([System.Collections.ArrayList]$items) {
        $count = $items.Count
        $result = New-Object System.Collections.ArrayList
        if ($count -le 1) {
            for ($z = 0; $z -lt $count; $z += 1) { [void]$result.Add($items[$z]) }
            return $result
        }
        $source = New-Object 'string[]' -ArgumentList $count
        $target = New-Object 'string[]' -ArgumentList $count
        for ($z = 0; $z -lt $count; $z += 1) { $source[$z] = [string]$items[$z] }
        $width = 1
        while ($width -lt $count) {
            $leftStart = 0
            while ($leftStart -lt $count) {
                $mid = [Math]::Min($leftStart + $width, $count)
                $rightEnd = [Math]::Min($leftStart + (2 * $width), $count)
                $i = $leftStart
                $j = $mid
                $k = $leftStart
                while ($i -lt $mid -and $j -lt $rightEnd) {
                    if ([ScalarSorter]::Compare($source[$i], $source[$j]) -le 0) {
                        $target[$k] = $source[$i]
                        $i += 1
                    } else {
                        $target[$k] = $source[$j]
                        $j += 1
                    }
                    $k += 1
                }
                while ($i -lt $mid) {
                    $target[$k] = $source[$i]
                    $i += 1
                    $k += 1
                }
                while ($j -lt $rightEnd) {
                    $target[$k] = $source[$j]
                    $j += 1
                    $k += 1
                }
                $leftStart += (2 * $width)
            }
            $tmp = $source
            $source = $target
            $target = $tmp
            $width = $width * 2
        }
        for ($z = 0; $z -lt $count; $z += 1) { [void]$result.Add($source[$z]) }
        return $result
    }
}

function Read-Utf8JsonText {
    param([string]$LiteralPath)
    $bytes = [System.IO.File]::ReadAllBytes($LiteralPath)
    $utf8 = [System.Text.UTF8Encoding]::new($false, $true)
    try {
        $text = $utf8.GetString($bytes)
    } catch {
        throw 'Input is not valid UTF-8'
    }
    if ($text.Length -gt 0 -and [int]$text[0] -eq 65279) {
        $text = $text.Substring(1)
    }
    return $text
}

function ConvertTo-JsonStringLiteral {
    param([string]$Value)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $idx = 0
    $len = $Value.Length
    while ($idx -lt $len) {
        $ch = $Value[$idx]
        $code = [int]$ch
        if ($code -eq 34) {
            [void]$sb.Append('\"')
        } elseif ($code -eq 92) {
            [void]$sb.Append('\\')
        } elseif ($code -eq 8) {
            [void]$sb.Append('\b')
        } elseif ($code -eq 12) {
            [void]$sb.Append('\f')
        } elseif ($code -eq 10) {
            [void]$sb.Append('\n')
        } elseif ($code -eq 13) {
            [void]$sb.Append('\r')
        } elseif ($code -eq 9) {
            [void]$sb.Append('\t')
        } elseif ($code -lt 32) {
            [void]$sb.Append(('\u{0:X4}' -f $code))
        } elseif ($code -ge 55296 -and $code -le 56319) {
            if (($idx + 1) -lt $len) {
                $nextCode = [int]$Value[$idx + 1]
                if ($nextCode -ge 56320 -and $nextCode -le 57343) {
                    [void]$sb.Append($ch)
                    [void]$sb.Append($Value[$idx + 1])
                    $idx += 1
                } else {
                    [void]$sb.Append(('\u{0:X4}' -f $code))
                }
            } else {
                [void]$sb.Append(('\u{0:X4}' -f $code))
            }
        } elseif ($code -ge 56320 -and $code -le 57343) {
            [void]$sb.Append(('\u{0:X4}' -f $code))
        } else {
            [void]$sb.Append($ch)
        }
        $idx += 1
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

$ErrorActionPreference = 'Stop'

try {
    $positional = @($args)
    if ($positional.Count -ne 1) { throw 'Expected exactly one argument: ROOT' }
    if ($null -eq $positional[0]) { throw 'ROOT is missing' }
    $rootArg = [string]$positional[0]
    if ($rootArg.Length -eq 0) { throw 'ROOT is empty' }

    $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    if (-not [System.IO.Directory]::Exists($rootFull)) { throw 'ROOT is not an existing directory' }

    $settingsPath = [System.IO.Path]::Combine($rootFull, 'settings.json')
    if (-not [System.IO.File]::Exists($settingsPath)) { throw 'settings.json is missing' }

    $settingsText = Read-Utf8JsonText $settingsPath
    $settingsParser = [StrictJsonParser]::new($settingsText)
    $settingsDoc = $settingsParser.ParseDocument()
    if (-not ($settingsDoc -is [System.Collections.IDictionary])) { throw 'settings.json must be a JSON object' }
    if (-not $settingsDoc.ContainsKey('enabled')) { throw 'settings.json is missing enabled' }
    $enabledValue = $settingsDoc['enabled']
    if (-not ($enabledValue -is [bool])) { throw 'enabled must be a boolean' }

    if (-not $enabledValue) {
        exit 0
    }

    $jobsDir = [System.IO.Path]::Combine($rootFull, 'jobs')
    if (-not [System.IO.Directory]::Exists($jobsDir)) { throw 'jobs directory is missing' }

    $entries = [System.IO.Directory]::GetFiles($jobsDir)
    $failedNames = New-Object System.Collections.ArrayList

    foreach ($entryPath in $entries) {
        $leafName = [System.IO.Path]::GetFileName($entryPath)
        if (-not ($leafName.EndsWith('.json', [System.StringComparison]::Ordinal))) { continue }
        if (-not [System.IO.File]::Exists($entryPath)) { throw 'Job entry is not a regular file' }

        $jobText = Read-Utf8JsonText $entryPath
        $jobParser = [StrictJsonParser]::new($jobText)
        $jobDoc = $jobParser.ParseDocument()
        if (-not ($jobDoc -is [System.Collections.IDictionary])) { throw 'Job file must be a JSON object' }
        if (-not $jobDoc.ContainsKey('failed')) { throw 'Job file is missing failed' }
        $failedValue = $jobDoc['failed']
        if (-not ($failedValue -is [bool])) { throw 'failed must be a boolean' }
        if (-not $jobDoc.ContainsKey('name')) { throw 'Job file is missing name' }
        $nameValue = $jobDoc['name']
        if (-not ($nameValue -is [string])) { throw 'name must be a string' }
        if ($nameValue.Length -eq 0) { throw 'name must be nonempty' }

        if ($failedValue) {
            [void]$failedNames.Add($nameValue)
        }
    }

    $sortedNames = [ScalarSorter]::Sort($failedNames)
    $outBuilder = New-Object System.Text.StringBuilder
    [void]$outBuilder.Append('[')
    for ($idx = 0; $idx -lt $sortedNames.Count; $idx += 1) {
        if ($idx -gt 0) { [void]$outBuilder.Append(',') }
        [void]$outBuilder.Append((ConvertTo-JsonStringLiteral $sortedNames[$idx]))
    }
    [void]$outBuilder.Append(']')

    $outputPath = [System.IO.Path]::Combine($rootFull, 'failed.json')
    if ([System.IO.Directory]::Exists($outputPath)) { throw 'failed.json is a directory' }

    $utf8Strict = [System.Text.UTF8Encoding]::new($false, $true)
    $outBytes = $utf8Strict.GetBytes($outBuilder.ToString())

    $tempPath = [System.IO.Path]::Combine($rootFull, ('.failed.json.tmp.' + [System.Guid]::NewGuid().ToString('N')))
    $tempExists = $false
    $stream = $null
    try {
        $stream = [System.IO.File]::Open($tempPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $tempExists = $true
        $stream.Write($outBytes, 0, $outBytes.Length)
        $stream.Flush($true)
        $stream.Dispose()
        $stream = $null
        if ([System.IO.File]::Exists($outputPath)) {
            [System.IO.File]::Replace($tempPath, $outputPath, [NullString]::Value)
            $tempExists = $false
        } else {
            [System.IO.File]::Move($tempPath, $outputPath)
            $tempExists = $false
        }
    } catch {
        if ($null -ne $stream) {
            try { $stream.Dispose() } catch { }
        }
        if ($tempExists -and [System.IO.File]::Exists($tempPath)) {
            try { [System.IO.File]::Delete($tempPath) } catch { }
        }
        throw
    }

    exit 0
}
catch {
    [Console]::Error.WriteLine('Error: ' + $_.Exception.Message)
    exit 1
}
