$ErrorActionPreference = 'Stop'

function Skip-JsonWs {
    param($State)
    $text = $State['Text']
    $len = $State['Len']
    $idx = $State['Pos']
    while ($idx -lt $len) {
        $code = [int]$text[$idx]
        if ($code -eq 32 -or $code -eq 9 -or $code -eq 10 -or $code -eq 13) {
            $idx = $idx + 1
        } else {
            break
        }
    }
    $State['Pos'] = $idx
}

function Read-JsonString {
    param($State)
    $text = $State['Text']
    $len = $State['Len']
    $idx = $State['Pos']
    if ($idx -ge $len -or [int]$text[$idx] -ne 34) {
        throw 'Expected JSON string'
    }
    $idx = $idx + 1
    $builder = New-Object System.Text.StringBuilder
    while ($idx -lt $len) {
        $ch = $text[$idx]
        $code = [int]$ch
        if ($code -eq 34) {
            $idx = $idx + 1
            $State['Pos'] = $idx
            return $builder.ToString()
        }
        if ($code -lt 32) {
            throw 'Unescaped control character in JSON string'
        }
        if ($code -eq 92) {
            $idx = $idx + 1
            if ($idx -ge $len) {
                throw 'Unterminated escape in JSON string'
            }
            $esc = $text[$idx]
            if ($esc -ceq '"') {
                [void]$builder.Append([char]34)
                $idx = $idx + 1
            } elseif ($esc -ceq '\') {
                [void]$builder.Append([char]92)
                $idx = $idx + 1
            } elseif ($esc -ceq '/') {
                [void]$builder.Append([char]47)
                $idx = $idx + 1
            } elseif ($esc -ceq 'b') {
                [void]$builder.Append([char]8)
                $idx = $idx + 1
            } elseif ($esc -ceq 'f') {
                [void]$builder.Append([char]12)
                $idx = $idx + 1
            } elseif ($esc -ceq 'n') {
                [void]$builder.Append([char]10)
                $idx = $idx + 1
            } elseif ($esc -ceq 'r') {
                [void]$builder.Append([char]13)
                $idx = $idx + 1
            } elseif ($esc -ceq 't') {
                [void]$builder.Append([char]9)
                $idx = $idx + 1
            } elseif ($esc -ceq 'u') {
                $hexStart = $idx + 1
                if ($hexStart + 4 -gt $len) {
                    throw 'Incomplete unicode escape in JSON string'
                }
                $hex = $text.Substring($hexStart, 4)
                for ($k = 0; $k -lt 4; $k = $k + 1) {
                    $hc = [int]$hex[$k]
                    $isHex = ($hc -ge 48 -and $hc -le 57) -or ($hc -ge 65 -and $hc -le 70) -or ($hc -ge 97 -and $hc -le 102)
                    if (-not $isHex) {
                        throw 'Invalid unicode escape in JSON string'
                    }
                }
                $cp = [Convert]::ToInt32($hex, 16)
                [void]$builder.Append([char]$cp)
                $idx = $hexStart + 4
            } else {
                throw 'Invalid escape in JSON string'
            }
        } else {
            [void]$builder.Append($ch)
            $idx = $idx + 1
        }
    }
    throw 'Unterminated JSON string'
}

function Read-JsonNumber {
    param($State)
    $text = $State['Text']
    $len = $State['Len']
    $idx = $State['Pos']
    if ($idx -lt $len -and [int]$text[$idx] -eq 45) {
        $idx = $idx + 1
    }
    if ($idx -ge $len) {
        throw 'Invalid JSON number'
    }
    $c = [int]$text[$idx]
    if ($c -eq 48) {
        $idx = $idx + 1
    } elseif ($c -ge 49 -and $c -le 57) {
        $idx = $idx + 1
        while ($idx -lt $len) {
            $d = [int]$text[$idx]
            if ($d -ge 48 -and $d -le 57) {
                $idx = $idx + 1
            } else {
                break
            }
        }
    } else {
        throw 'Invalid JSON number'
    }
    if ($idx -lt $len -and [int]$text[$idx] -eq 46) {
        $idx = $idx + 1
        if ($idx -ge $len) {
            throw 'Invalid JSON number fraction'
        }
        $d = [int]$text[$idx]
        if ($d -lt 48 -or $d -gt 57) {
            throw 'Invalid JSON number fraction'
        }
        while ($idx -lt $len) {
            $d = [int]$text[$idx]
            if ($d -ge 48 -and $d -le 57) {
                $idx = $idx + 1
            } else {
                break
            }
        }
    }
    if ($idx -lt $len) {
        $ec = [int]$text[$idx]
        if ($ec -eq 101 -or $ec -eq 69) {
            $idx = $idx + 1
            if ($idx -lt $len) {
                $sc = [int]$text[$idx]
                if ($sc -eq 43 -or $sc -eq 45) {
                    $idx = $idx + 1
                }
            }
            if ($idx -ge $len) {
                throw 'Invalid JSON number exponent'
            }
            $d = [int]$text[$idx]
            if ($d -lt 48 -or $d -gt 57) {
                throw 'Invalid JSON number exponent'
            }
            while ($idx -lt $len) {
                $d = [int]$text[$idx]
                if ($d -ge 48 -and $d -le 57) {
                    $idx = $idx + 1
                } else {
                    break
                }
            }
        }
    }
    $State['Pos'] = $idx
}

function Read-JsonValue {
    param($State, [int]$Depth)
    Skip-JsonWs $State
    $text = $State['Text']
    $len = $State['Len']
    $idx = $State['Pos']
    if ($idx -ge $len) {
        throw 'Unexpected end of JSON document'
    }
    $start = $idx
    $code = [int]$text[$idx]
    if ($code -eq 123) {
        Parse-JsonObject $State $Depth
        $State['LastType'] = 'object'
        $State['LastBool'] = $false
        $State['LastString'] = $null
    } elseif ($code -eq 91) {
        Parse-JsonArray $State $Depth
        $State['LastType'] = 'array'
        $State['LastBool'] = $false
        $State['LastString'] = $null
    } elseif ($code -eq 34) {
        $decoded = Read-JsonString $State
        $State['LastType'] = 'string'
        $State['LastBool'] = $false
        $State['LastString'] = $decoded
    } elseif ($code -eq 116) {
        if ($idx + 4 -gt $len -or -not ($text.Substring($idx, 4) -ceq 'true')) {
            throw 'Invalid JSON literal'
        }
        $State['Pos'] = $idx + 4
        $State['LastType'] = 'boolean'
        $State['LastBool'] = $true
        $State['LastString'] = $null
    } elseif ($code -eq 102) {
        if ($idx + 5 -gt $len -or -not ($text.Substring($idx, 5) -ceq 'false')) {
            throw 'Invalid JSON literal'
        }
        $State['Pos'] = $idx + 5
        $State['LastType'] = 'boolean'
        $State['LastBool'] = $false
        $State['LastString'] = $null
    } elseif ($code -eq 110) {
        if ($idx + 4 -gt $len -or -not ($text.Substring($idx, 4) -ceq 'null')) {
            throw 'Invalid JSON literal'
        }
        $State['Pos'] = $idx + 4
        $State['LastType'] = 'null'
        $State['LastBool'] = $false
        $State['LastString'] = $null
    } elseif ($code -eq 45 -or ($code -ge 48 -and $code -le 57)) {
        Read-JsonNumber $State
        $State['LastType'] = 'number'
        $State['LastBool'] = $false
        $State['LastString'] = $null
    } else {
        throw 'Invalid JSON value'
    }
    $State['LastStart'] = $start
    $State['LastEnd'] = $State['Pos']
}

function Parse-JsonArray {
    param($State, [int]$Depth)
    $text = $State['Text']
    $len = $State['Len']
    $idx = $State['Pos']
    if ($idx -ge $len -or [int]$text[$idx] -ne 91) {
        throw 'Expected JSON array'
    }
    $State['Pos'] = $idx + 1
    Skip-JsonWs $State
    $idx = $State['Pos']
    if ($idx -lt $len -and [int]$text[$idx] -eq 93) {
        $State['Pos'] = $idx + 1
        return
    }
    while ($true) {
        Read-JsonValue $State ($Depth + 1)
        Skip-JsonWs $State
        $idx = $State['Pos']
        if ($idx -ge $len) {
            throw 'Unterminated JSON array'
        }
        $c = [int]$text[$idx]
        if ($c -eq 44) {
            $State['Pos'] = $idx + 1
            continue
        }
        if ($c -eq 93) {
            $State['Pos'] = $idx + 1
            return
        }
        throw 'Expected comma or end of JSON array'
    }
}

function Parse-JsonObject {
    param($State, [int]$Depth)
    $text = $State['Text']
    $len = $State['Len']
    $idx = $State['Pos']
    if ($idx -ge $len -or [int]$text[$idx] -ne 123) {
        throw 'Expected JSON object'
    }
    $State['Pos'] = $idx + 1
    Skip-JsonWs $State
    $idx = $State['Pos']
    if ($idx -lt $len -and [int]$text[$idx] -eq 125) {
        $State['Pos'] = $idx + 1
        return
    }
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    while ($true) {
        Skip-JsonWs $State
        $idx = $State['Pos']
        if ($idx -ge $len -or [int]$text[$idx] -ne 34) {
            throw 'Expected JSON object key'
        }
        $key = Read-JsonString $State
        if (-not $seen.Add($key)) {
            throw 'Duplicate JSON key'
        }
        Skip-JsonWs $State
        $idx = $State['Pos']
        if ($idx -ge $len -or [int]$text[$idx] -ne 58) {
            throw 'Expected colon after JSON object key'
        }
        $State['Pos'] = $idx + 1
        Read-JsonValue $State ($Depth + 1)
        if ($Depth -eq 0) {
            $desc = @{
                'Type' = $State['LastType']
                'Bool' = $State['LastBool']
                'String' = $State['LastString']
                'Start' = $State['LastStart']
                'End' = $State['LastEnd']
            }
            $State['Top'][$key] = $desc
        }
        Skip-JsonWs $State
        $idx = $State['Pos']
        if ($idx -ge $len) {
            throw 'Unterminated JSON object'
        }
        $c = [int]$text[$idx]
        if ($c -eq 44) {
            $State['Pos'] = $idx + 1
            continue
        }
        if ($c -eq 125) {
            $State['Pos'] = $idx + 1
            return
        }
        throw 'Expected comma or end of JSON object'
    }
}

function Parse-JsonDocument {
    param([string]$Text)
    $st = @{}
    $st['Text'] = $Text
    $st['Len'] = $Text.Length
    $st['Pos'] = 0
    $st['LastType'] = ''
    $st['LastBool'] = $false
    $st['LastString'] = $null
    $st['LastStart'] = 0
    $st['LastEnd'] = 0
    $st['Top'] = [System.Collections.Generic.Dictionary[string,object]]::new()
    Parse-JsonObject $st 0
    Skip-JsonWs $st
    if ($st['Pos'] -ne $st['Len']) {
        throw 'Trailing content in JSON document'
    }
    return $st
}

function Read-JsonFile {
    param([string]$FilePath)
    $attrs = [System.IO.File]::GetAttributes($FilePath)
    if (($attrs -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'Input path is not a regular file'
    }
    if (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Input path must not be a link'
    }
    $bytes = [System.IO.File]::ReadAllBytes($FilePath)
    $offset = 0
    if ($bytes.Length -ge 3 -and [int]$bytes[0] -eq 239 -and [int]$bytes[1] -eq 187 -and [int]$bytes[2] -eq 191) {
        $offset = 3
    }
    $enc = [System.Text.UTF8Encoding]::new($false, $true)
    try {
        $text = $enc.GetString($bytes, $offset, $bytes.Length - $offset)
    } catch {
        throw 'Input file is not valid UTF-8'
    }
    $result = @{
        'Bytes' = $bytes
        'Text' = $text
        'Offset' = $offset
        'Encoding' = $enc
    }
    return $result
}

function Read-VoteFile {
    param([string]$FilePath)
    $file = Read-JsonFile $FilePath
    $doc = Parse-JsonDocument $file['Text']
    $top = $doc['Top']
    if (-not $top.ContainsKey('approve') -or -not $top.ContainsKey('veto')) {
        throw 'Vote file lacks required boolean fields'
    }
    $approveDesc = $top['approve']
    $vetoDesc = $top['veto']
    if ($approveDesc['Type'] -cne 'boolean' -or $vetoDesc['Type'] -cne 'boolean') {
        throw 'Vote fields must be booleans'
    }
    $result = @{
        'Approve' = [bool]$approveDesc['Bool']
        'Veto' = [bool]$vetoDesc['Bool']
    }
    return $result
}

$exitCode = 0
try {
    if ($null -eq $args -or $args.Count -lt 1) {
        throw 'Missing ROOT argument'
    }
    $rootArg = [string]$args[0]
    if ($rootArg.Length -eq 0) {
        throw 'ROOT argument is empty'
    }
    if ([System.IO.Path]::IsPathRooted($rootArg)) {
        $rootFull = [System.IO.Path]::GetFullPath($rootArg)
    } else {
        $baseDir = [string]$PWD.ProviderPath
        $rootFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($baseDir, $rootArg))
    }
    if (-not [System.IO.Directory]::Exists($rootFull)) {
        throw 'ROOT is not an existing directory'
    }
    $rootAttrs = [System.IO.File]::GetAttributes($rootFull)
    if (($rootAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link'
    }

    $statePath = [System.IO.Path]::Combine($rootFull, 'state.json')
    $stateFile = Read-JsonFile $statePath
    $stateDoc = Parse-JsonDocument $stateFile['Text']
    $stateTop = $stateDoc['Top']
    if (-not $stateTop.ContainsKey('frozen')) {
        throw 'state.json lacks frozen field'
    }
    $frozenDesc = $stateTop['frozen']
    if ($frozenDesc['Type'] -cne 'boolean') {
        throw 'frozen field must be boolean'
    }
    if ([bool]$frozenDesc['Bool']) {
        exit 0
    }

    $voteNames = @('a.json', 'b.json', 'c.json')
    $voteResults = @()
    foreach ($voteName in $voteNames) {
        $votePath = [System.IO.Path]::Combine($rootFull, $voteName)
        $voteResults += Read-VoteFile $votePath
    }

    $approvedCount = 0
    $hasVeto = $false
    foreach ($vote in $voteResults) {
        if ($vote['Veto']) {
            $hasVeto = $true
        }
        if ($vote['Approve']) {
            $approvedCount = $approvedCount + 1
        }
    }

    if ($hasVeto) {
        throw 'Deployment vetoed'
    }
    if ($approvedCount -lt 2) {
        exit 0
    }

    if (-not $stateTop.ContainsKey('channel')) {
        throw 'state.json lacks channel field'
    }
    $channelDesc = $stateTop['channel']
    if ($channelDesc['Type'] -cne 'string') {
        throw 'channel field must be a string'
    }
    if ($channelDesc['String'] -ceq 'stable') {
        exit 0
    }

    $oldText = $stateFile['Text']
    $startIdx = [int]$channelDesc['Start']
    $endIdx = [int]$channelDesc['End']
    $newText = $oldText.Substring(0, $startIdx) + '"stable"' + $oldText.Substring($endIdx)
    $newBody = $stateFile['Encoding'].GetBytes($newText)
    $offset = [int]$stateFile['Offset']
    if ($offset -gt 0) {
        $totalLen = $offset + $newBody.Length
        $newBytes = [byte[]]::new($totalLen)
        [System.Array]::Copy($stateFile['Bytes'], 0, $newBytes, 0, $offset)
        [System.Array]::Copy($newBody, 0, $newBytes, $offset, $newBody.Length)
    } else {
        $newBytes = $newBody
    }
    [System.IO.File]::WriteAllBytes($statePath, $newBytes)
    exit 0
} catch {
    $exitCode = 1
    try {
        [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    } catch {
    }
}
exit $exitCode
