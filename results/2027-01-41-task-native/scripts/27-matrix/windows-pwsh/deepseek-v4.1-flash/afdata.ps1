$ErrorActionPreference = 'Continue'

try {
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [Console]::OutputEncoding = $utf8NoBom
} catch {
}

function Stop-Invalid {
    param([string]$Reason)
    [Console]::Error.WriteLine('invalid input: ' + $Reason)
    exit 1
}

function Test-MarkerLine {
    param([string]$Text, [string]$Marker)
    if (-not $Text.StartsWith($Marker, [System.StringComparison]::Ordinal)) {
        return $false
    }
    if ($Text.Length -eq $Marker.Length) {
        return $true
    }
    $following = $Text[$Marker.Length]
    if ($following -ne ' ' -and $following -ne "`t") {
        return $false
    }
    $markerIndex = $Marker.Length
    while ($markerIndex -lt $Text.Length -and ($Text[$markerIndex] -eq ' ' -or $Text[$markerIndex] -eq "`t")) {
        $markerIndex++
    }
    if ($markerIndex -ge $Text.Length) {
        return $true
    }
    return ($Text[$markerIndex] -eq '#')
}

if ($args.Count -ne 1) {
    Stop-Invalid 'expected exactly one ROOT argument'
}
$rootArgument = $args[0]
if ($null -eq $rootArgument) {
    Stop-Invalid 'ROOT must not be null'
}
$rootArgumentText = [string]$rootArgument
if ($rootArgumentText.Length -eq 0) {
    Stop-Invalid 'ROOT must not be empty'
}

try {
    $rootEntry = Get-Item -LiteralPath $rootArgumentText -Force -ErrorAction Stop
} catch {
    Stop-Invalid 'ROOT does not exist or is not accessible'
}
if ($null -eq $rootEntry -or -not ($rootEntry -is [System.IO.DirectoryInfo])) {
    Stop-Invalid 'ROOT must be a directory'
}
if (($rootEntry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    Stop-Invalid 'ROOT must not be a link'
}
$rootFullPath = [string]$rootEntry.FullName
$buildPath = [System.IO.Path]::Combine($rootFullPath, 'build.yaml')

try {
    $buildEntry = Get-Item -LiteralPath $buildPath -Force -ErrorAction Stop
} catch {
    Stop-Invalid 'build.yaml is missing or is not accessible'
}
if ($null -eq $buildEntry -or -not ($buildEntry -is [System.IO.FileInfo])) {
    Stop-Invalid 'build.yaml must be a regular file'
}
if (($buildEntry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    Stop-Invalid 'build.yaml must not be a link'
}

$targetPointer = '/jobs/test/strategy/matrix/retry'

$rootReadOutput = & afdata read $buildPath --input-format yaml --raw --to json --require-type object --reveal-secret 2>$null
$rootReadStatus = $LASTEXITCODE
if ($rootReadStatus -ne 0) {
    Stop-Invalid 'build.yaml is not a valid YAML block mapping'
}
$rootJsonText = [string]::Join("`n", @($rootReadOutput))
if ([string]::IsNullOrWhiteSpace($rootJsonText)) {
    Stop-Invalid 'YAML mapping produced no document'
}
try {
    $rootDocument = ConvertFrom-Json -InputObject $rootJsonText -ErrorAction Stop
} catch {
    Stop-Invalid 'YAML mapping could not be read'
}
if ($null -eq $rootDocument -or -not ($rootDocument -is [System.Management.Automation.PSCustomObject])) {
    Stop-Invalid 'YAML root must be a mapping'
}

$oldValueOutput = & afdata read $buildPath $targetPointer --input-format yaml --raw --require-source-type integer 2>$null
$oldValueStatus = $LASTEXITCODE
if ($oldValueStatus -ne 0) {
    Stop-Invalid 'target value is missing or is not an integer'
}
$oldValueText = [string]::Join("`n", @($oldValueOutput))
if ($oldValueText -cne '2') {
    Stop-Invalid 'target value must be integer 2'
}

$linesOutput = & afdata text lines $buildPath --raw --to json 2>$null
$linesStatus = $LASTEXITCODE
if ($linesStatus -ne 0) {
    Stop-Invalid 'build.yaml is not valid UTF-8 text'
}
$linesJsonText = [string]::Join("`n", @($linesOutput))
try {
    $lineData = ConvertFrom-Json -InputObject $linesJsonText -ErrorAction Stop
} catch {
    Stop-Invalid 'build.yaml lines could not be decoded'
}
if ($null -eq $lineData -or -not ($lineData -is [System.Array])) {
    Stop-Invalid 'build.yaml lines must be a list'
}
for ($elementIndex = 0; $elementIndex -lt $lineData.Count; $elementIndex++) {
    if (-not ($lineData[$elementIndex] -is [string])) {
        Stop-Invalid 'build.yaml contains an invalid line value'
    }
}
if ($lineData.Count -gt 0) {
    $firstLineText = [string]$lineData[0]
    if ($firstLineText.Length -gt 0 -and [int]$firstLineText[0] -eq 0xFEFF) {
        $lineData[0] = $firstLineText.Substring(1)
    }
}

$sawMappingLine = $false
$sawDocumentEnd = $false
$indentStack = New-Object System.Collections.ArrayList
$openStack = New-Object System.Collections.ArrayList
$plainKeyBadStart = '&*!|>@`%,]}:[{'
$tabChar = "`t"

for ($lineNumber = 0; $lineNumber -lt $lineData.Count; $lineNumber++) {
    $lineText = [string]$lineData[$lineNumber]
    $lineLength = $lineText.Length
    $indentLength = 0
    while ($indentLength -lt $lineLength) {
        $indentChar = $lineText[$indentLength]
        if ($indentChar -eq ' ') {
            $indentLength++
            continue
        }
        if ($indentChar -eq $tabChar) {
            Stop-Invalid 'tab indentation is not allowed'
        }
        break
    }
    if ($indentLength -eq $lineLength) {
        continue
    }
    $contentText = $lineText.Substring($indentLength)
    if ($contentText[0] -eq '#') {
        continue
    }
    if ($sawDocumentEnd) {
        Stop-Invalid 'content after document end is not allowed'
    }
    if ($indentLength -eq 0) {
        if (Test-MarkerLine -Text $contentText -Marker '---') {
            if ($sawMappingLine -or $indentStack.Count -gt 0) {
                Stop-Invalid 'invalid document start marker'
            }
            continue
        }
        if (Test-MarkerLine -Text $contentText -Marker '...') {
            if (-not $sawMappingLine) {
                Stop-Invalid 'invalid document end marker'
            }
            $sawDocumentEnd = $true
            continue
        }
    }

    $contentLength = $contentText.Length
    $contentFirst = $contentText[0]
    if ($contentFirst -eq '[' -or $contentFirst -eq '{' -or $contentFirst -eq ']' -or $contentFirst -eq '}' -or $contentFirst -eq '%') {
        Stop-Invalid 'flow collections and directives are not allowed'
    }
    if (($contentFirst -eq '-' -or $contentFirst -eq '?') -and ($contentLength -eq 1 -or $contentText[1] -eq ' ' -or $contentText[1] -eq $tabChar)) {
        Stop-Invalid 'sequences and complex keys are not allowed'
    }

    $colonIndex = -1
    if ($contentFirst -eq "'") {
        $scanIndex = 1
        $closedQuote = $false
        while ($scanIndex -lt $contentLength) {
            if ($contentText[$scanIndex] -eq "'") {
                if ($scanIndex + 1 -lt $contentLength -and $contentText[$scanIndex + 1] -eq "'") {
                    $scanIndex += 2
                    continue
                }
                $closedQuote = $true
                $scanIndex++
                break
            }
            $scanIndex++
        }
        if (-not $closedQuote) {
            Stop-Invalid 'unterminated or multiline quoted key'
        }
        while ($scanIndex -lt $contentLength -and ($contentText[$scanIndex] -eq ' ' -or $contentText[$scanIndex] -eq $tabChar)) {
            $scanIndex++
        }
        if ($scanIndex -ge $contentLength -or $contentText[$scanIndex] -ne ':') {
            Stop-Invalid 'quoted key is missing its colon'
        }
        $colonIndex = $scanIndex
    } elseif ($contentFirst -eq '"') {
        $scanIndex = 1
        $closedQuote = $false
        while ($scanIndex -lt $contentLength) {
            $scanChar = $contentText[$scanIndex]
            if ($scanChar -eq '\') {
                if ($scanIndex + 1 -ge $contentLength) {
                    break
                }
                $scanIndex += 2
                continue
            }
            if ($scanChar -eq '"') {
                $closedQuote = $true
                $scanIndex++
                break
            }
            $scanIndex++
        }
        if (-not $closedQuote) {
            Stop-Invalid 'unterminated or multiline quoted key'
        }
        while ($scanIndex -lt $contentLength -and ($contentText[$scanIndex] -eq ' ' -or $contentText[$scanIndex] -eq $tabChar)) {
            $scanIndex++
        }
        if ($scanIndex -ge $contentLength -or $contentText[$scanIndex] -ne ':') {
            Stop-Invalid 'quoted key is missing its colon'
        }
        $colonIndex = $scanIndex
    } else {
        if ($plainKeyBadStart.IndexOf($contentFirst) -ge 0) {
            Stop-Invalid 'key uses unsupported YAML syntax'
        }
        $scanIndex = 0
        while ($scanIndex -lt $contentLength) {
            $scanChar = $contentText[$scanIndex]
            if ($scanChar -eq '#' -and $scanIndex -gt 0 -and ($contentText[$scanIndex - 1] -eq ' ' -or $contentText[$scanIndex - 1] -eq $tabChar)) {
                break
            }
            if ($scanChar -eq ':') {
                if ($scanIndex + 1 -ge $contentLength) {
                    $colonIndex = $scanIndex
                    break
                }
                $nextChar = $contentText[$scanIndex + 1]
                if ($nextChar -eq ' ' -or $nextChar -eq $tabChar) {
                    $colonIndex = $scanIndex
                    break
                }
            }
            $scanIndex++
        }
        if ($colonIndex -lt 0) {
            Stop-Invalid 'line is not a simple block mapping entry'
        }
        $keyEnd = $colonIndex
        while ($keyEnd -gt 0 -and ($contentText[$keyEnd - 1] -eq ' ' -or $contentText[$keyEnd - 1] -eq $tabChar)) {
            $keyEnd--
        }
        if ($keyEnd -eq 0) {
            Stop-Invalid 'mapping key must not be empty'
        }
        $plainKeyValue = $contentText.Substring(0, $keyEnd)
        if ($plainKeyValue -eq '<<') {
            Stop-Invalid 'merge keys are not allowed'
        }
    }

    if ($colonIndex + 1 -lt $contentLength) {
        $afterColonChar = $contentText[$colonIndex + 1]
        if ($afterColonChar -ne ' ' -and $afterColonChar -ne $tabChar) {
            Stop-Invalid 'mapping colon must be followed by a space'
        }
    }

    if ($colonIndex + 1 -lt $contentLength) {
        $afterColonText = $contentText.Substring($colonIndex + 1)
    } else {
        $afterColonText = ''
    }
    $valueStart = 0
    while ($valueStart -lt $afterColonText.Length -and ($afterColonText[$valueStart] -eq ' ' -or $afterColonText[$valueStart] -eq $tabChar)) {
        $valueStart++
    }
    $hasScalarValue = $false
    if ($valueStart -lt $afterColonText.Length -and $afterColonText[$valueStart] -ne '#') {
        $hasScalarValue = $true
        $valueText = $afterColonText.Substring($valueStart)
        $valueLength = $valueText.Length
        $valueFirst = $valueText[0]
        if ($valueFirst -eq "'") {
            $scanIndex = 1
            $closedQuote = $false
            while ($scanIndex -lt $valueLength) {
                if ($valueText[$scanIndex] -eq "'") {
                    if ($scanIndex + 1 -lt $valueLength -and $valueText[$scanIndex + 1] -eq "'") {
                        $scanIndex += 2
                        continue
                    }
                    $closedQuote = $true
                    $scanIndex++
                    break
                }
                $scanIndex++
            }
            if (-not $closedQuote) {
                Stop-Invalid 'unterminated or multiline quoted scalar'
            }
            while ($scanIndex -lt $valueLength -and ($valueText[$scanIndex] -eq ' ' -or $valueText[$scanIndex] -eq $tabChar)) {
                $scanIndex++
            }
            if ($scanIndex -lt $valueLength -and $valueText[$scanIndex] -ne '#') {
                Stop-Invalid 'unexpected text after quoted scalar'
            }
        } elseif ($valueFirst -eq '"') {
            $scanIndex = 1
            $closedQuote = $false
            while ($scanIndex -lt $valueLength) {
                $scanChar = $valueText[$scanIndex]
                if ($scanChar -eq '\') {
                    if ($scanIndex + 1 -ge $valueLength) {
                        break
                    }
                    $scanIndex += 2
                    continue
                }
                if ($scanChar -eq '"') {
                    $closedQuote = $true
                    $scanIndex++
                    break
                }
                $scanIndex++
            }
            if (-not $closedQuote) {
                Stop-Invalid 'unterminated or multiline quoted scalar'
            }
            while ($scanIndex -lt $valueLength -and ($valueText[$scanIndex] -eq ' ' -or $valueText[$scanIndex] -eq $tabChar)) {
                $scanIndex++
            }
            if ($scanIndex -lt $valueLength -and $valueText[$scanIndex] -ne '#') {
                Stop-Invalid 'unexpected text after quoted scalar'
            }
        } else {
            if ($valueFirst -eq '|' -or $valueFirst -eq '>') {
                Stop-Invalid 'multiline scalars are not allowed'
            }
            if ($valueFirst -eq '&' -or $valueFirst -eq '*') {
                Stop-Invalid 'anchors and aliases are not allowed'
            }
            if ($valueFirst -eq '[' -or $valueFirst -eq '{') {
                Stop-Invalid 'flow collections are not allowed'
            }
            if ($valueFirst -eq '!' -or $valueFirst -eq '@' -or $valueFirst -eq '`') {
                Stop-Invalid 'unsupported scalar indicator'
            }
        }
    }

    if (-not $sawMappingLine) {
        $sawMappingLine = $true
        $null = $indentStack.Add($indentLength)
        $null = $openStack.Add($false)
    } else {
        $topIndent = [int]$indentStack[$indentStack.Count - 1]
        if ($indentLength -gt $topIndent) {
            $parentOpenValue = [bool]$openStack[$openStack.Count - 1]
            if (-not $parentOpenValue) {
                Stop-Invalid 'unexpected indentation or multiline scalar'
            }
            $null = $indentStack.Add($indentLength)
            $null = $openStack.Add($false)
        } elseif ($indentLength -lt $topIndent) {
            while ($indentStack.Count -gt 1 -and $indentLength -lt [int]$indentStack[$indentStack.Count - 1]) {
                $indentStack.RemoveAt($indentStack.Count - 1)
                $openStack.RemoveAt($openStack.Count - 1)
            }
            if ($indentLength -ne [int]$indentStack[$indentStack.Count - 1]) {
                Stop-Invalid 'inconsistent indentation'
            }
        }
        if ($indentLength -ne [int]$indentStack[$indentStack.Count - 1]) {
            Stop-Invalid 'inconsistent indentation'
        }
    }
    $openStack[$openStack.Count - 1] = (-not $hasScalarValue)
}

if (-not $sawMappingLine) {
    Stop-Invalid 'YAML document must contain a block mapping'
}

$setOutput = & afdata set $buildPath $targetPointer --input-format yaml --json 3 --require-existing --require-source-type integer --expect $targetPointer --equals-json 2 --output json 2>$null
$setStatus = $LASTEXITCODE
if ($setStatus -ne 0) {
    Stop-Invalid 'target value could not be updated'
}

exit 0
