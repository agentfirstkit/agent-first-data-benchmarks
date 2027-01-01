$scriptArguments = $args

function Get-JsonStringEnd {
    param(
        [string]$SourceText,
        [int]$StartIndex
    )

    if ($StartIndex -lt 0 -or $StartIndex -ge $SourceText.Length -or $SourceText[$StartIndex] -ne '"') {
        throw 'Expected a JSON string.'
    }

    $scanIndex = $StartIndex + 1
    while ($scanIndex -lt $SourceText.Length) {
        $currentChar = $SourceText[$scanIndex]
        if ($currentChar -eq '\') {
            $scanIndex += 2
            continue
        }
        if ($currentChar -eq '"') {
            return ($scanIndex + 1)
        }
        $scanIndex++
    }
    throw 'Unterminated JSON string.'
}

function Skip-JsonValue {
    param(
        [string]$SourceText,
        [ref]$Position
    )

    while ($Position.Value -lt $SourceText.Length -and [char]::IsWhiteSpace($SourceText[$Position.Value])) {
        $Position.Value++
    }
    if ($Position.Value -ge $SourceText.Length) {
        throw 'Missing JSON value.'
    }

    $firstChar = $SourceText[$Position.Value]
    if ($firstChar -eq '"') {
        $Position.Value = Get-JsonStringEnd -SourceText $SourceText -StartIndex $Position.Value
        return
    }

    if ($firstChar -eq '{' -or $firstChar -eq '[') {
        $containerStack = New-Object 'System.Collections.Generic.Stack[char]'
        [void]$containerStack.Push($firstChar)
        $Position.Value++
        while ($Position.Value -lt $SourceText.Length -and $containerStack.Count -gt 0) {
            $currentChar = $SourceText[$Position.Value]
            if ($currentChar -eq '"') {
                $Position.Value = Get-JsonStringEnd -SourceText $SourceText -StartIndex $Position.Value
                continue
            }
            if ($currentChar -eq '{' -or $currentChar -eq '[') {
                [void]$containerStack.Push($currentChar)
            }
            elseif ($currentChar -eq '}' -or $currentChar -eq ']') {
                [void]$containerStack.Pop()
            }
            $Position.Value++
        }
        if ($containerStack.Count -ne 0) {
            throw 'Unterminated JSON container.'
        }
        return
    }

    while ($Position.Value -lt $SourceText.Length) {
        $currentChar = $SourceText[$Position.Value]
        if ([char]::IsWhiteSpace($currentChar) -or $currentChar -eq ',' -or $currentChar -eq ']' -or $currentChar -eq '}') {
            break
        }
        $Position.Value++
    }
    if ($Position.Value -eq 0) {
        throw 'Invalid JSON value.'
    }
}

function Get-TopLevelVersionSpan {
    param([string]$SourceText)

    $cursor = 0
    if ($SourceText.Length -gt 0 -and $SourceText[0] -eq [char]0xFEFF) {
        $cursor++
    }
    while ($cursor -lt $SourceText.Length -and [char]::IsWhiteSpace($SourceText[$cursor])) {
        $cursor++
    }
    if ($cursor -ge $SourceText.Length -or $SourceText[$cursor] -ne '{') {
        throw 'The JSON root must be an object.'
    }
    $cursor++

    while ($true) {
        while ($cursor -lt $SourceText.Length -and [char]::IsWhiteSpace($SourceText[$cursor])) {
            $cursor++
        }
        if ($cursor -lt $SourceText.Length -and $SourceText[$cursor] -eq '}') {
            break
        }

        $keyStart = $cursor
        $keyEnd = Get-JsonStringEnd -SourceText $SourceText -StartIndex $keyStart
        $keyLiteral = $SourceText.Substring($keyStart, $keyEnd - $keyStart)
        $decodedKey = ConvertFrom-Json -InputObject $keyLiteral -ErrorAction Stop
        $cursor = $keyEnd

        while ($cursor -lt $SourceText.Length -and [char]::IsWhiteSpace($SourceText[$cursor])) {
            $cursor++
        }
        if ($cursor -ge $SourceText.Length -or $SourceText[$cursor] -ne ':') {
            throw 'Invalid JSON object member.'
        }
        $cursor++
        while ($cursor -lt $SourceText.Length -and [char]::IsWhiteSpace($SourceText[$cursor])) {
            $cursor++
        }
        $valueStart = $cursor

        if ([string]::Equals([string]$decodedKey, 'version', [StringComparison]::Ordinal)) {
            if ($cursor -ge $SourceText.Length -or $SourceText[$cursor] -ne '"') {
                throw 'The top-level version field must be a string.'
            }
            $valueEnd = Get-JsonStringEnd -SourceText $SourceText -StartIndex $valueStart
            $valueLiteral = $SourceText.Substring($valueStart, $valueEnd - $valueStart)
            $decodedValue = ConvertFrom-Json -InputObject $valueLiteral -ErrorAction Stop
            return [pscustomobject]@{
                Start = $valueStart
                End = $valueEnd
                Value = [string]$decodedValue
            }
        }

        $positionRef = [ref]$cursor
        Skip-JsonValue -SourceText $SourceText -Position $positionRef
        $cursor = $positionRef.Value
        while ($cursor -lt $SourceText.Length -and [char]::IsWhiteSpace($SourceText[$cursor])) {
            $cursor++
        }
        if ($cursor -lt $SourceText.Length -and $SourceText[$cursor] -eq ',') {
            $cursor++
            continue
        }
        if ($cursor -lt $SourceText.Length -and $SourceText[$cursor] -eq '}') {
            break
        }
        throw 'Invalid JSON object separator.'
    }
    throw 'The top-level version field was not found.'
}

try {
    if ($scriptArguments.Count -ne 2) {
        throw 'Usage: solution.ps1 ROOT VERSION'
    }

    $rootArgument = [string]$scriptArguments[0]
    $desiredVersion = [string]$scriptArguments[1]
    if ($desiredVersion -cnotmatch '\A[0-9]+(?:\.[0-9]+)+\z') {
        throw 'VERSION must be a dotted numeric version.'
    }

    $rootFullPath = [System.IO.Path]::GetFullPath($rootArgument)
    $rootInfo = Get-Item -LiteralPath $rootFullPath -Force -ErrorAction Stop
    if (-not $rootInfo.PSIsContainer -or (($rootInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'ROOT must be a regular directory without links.'
    }

    $fileNames = @('app.json', 'lib.json')
    $preparedFiles = @()
    foreach ($fileName in $fileNames) {
        $filePath = [System.IO.Path]::GetFullPath((Join-Path -Path $rootFullPath -ChildPath $fileName))
        $fileInfo = Get-Item -LiteralPath $filePath -Force -ErrorAction Stop
        if ($fileInfo.PSIsContainer -or (($fileInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
            throw ("{0} must be a regular file without links." -f $fileName)
        }
        $fileBytes = [System.IO.File]::ReadAllBytes($filePath)
        $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
        $fileText = $utf8Strict.GetString($fileBytes)

        $eventLines = & afdata read $filePath '/version' --require-type string --output json --output-to stdout
        if ($LASTEXITCODE -ne 0) {
            throw ("afdata could not validate {0}." -f $fileName)
        }
        $eventText = [string]::Join("`n", [string[]]@($eventLines))
        $eventObject = ConvertFrom-Json -InputObject $eventText -ErrorAction Stop
        if ($null -eq $eventObject -or $eventObject.kind -cne 'result' -or $null -eq $eventObject.result -or -not ($eventObject.result.PSObject.Properties['value'])) {
            throw ("afdata returned an unexpected result for {0}." -f $fileName)
        }
        $afdataVersion = $eventObject.result.value
        if ($afdataVersion -isnot [string]) {
            throw ("The top-level version field in {0} must be a string." -f $fileName)
        }

        $versionSpan = Get-TopLevelVersionSpan -SourceText $fileText
        if (-not [string]::Equals($versionSpan.Value, $afdataVersion, [StringComparison]::Ordinal)) {
            throw ("Could not reconcile the top-level version in {0}." -f $fileName)
        }

        $byteStart = $utf8Strict.GetByteCount($fileText.Substring(0, $versionSpan.Start))
        $byteEnd = $utf8Strict.GetByteCount($fileText.Substring(0, $versionSpan.End))
        $replacementText = '"' + $desiredVersion + '"'
        $replacementBytes = $utf8Strict.GetBytes($replacementText)
        $newBytes = New-Object byte[] ($fileBytes.Length - ($byteEnd - $byteStart) + $replacementBytes.Length)
        if ($byteStart -gt 0) {
            [Array]::Copy($fileBytes, 0, $newBytes, 0, $byteStart)
        }
        [Array]::Copy($replacementBytes, 0, $newBytes, $byteStart, $replacementBytes.Length)
        $tailLength = $fileBytes.Length - $byteEnd
        if ($tailLength -gt 0) {
            [Array]::Copy($fileBytes, $byteEnd, $newBytes, $byteStart + $replacementBytes.Length, $tailLength)
        }

        $preparedFiles += [pscustomobject]@{
            Path = $filePath
            OriginalBytes = $fileBytes
            NewBytes = $newBytes
        }
    }

    foreach ($preparedFile in $preparedFiles) {
        $checkStream = [System.IO.File]::Open($preparedFile.Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)
        $checkStream.Dispose()
    }
    foreach ($preparedFile in $preparedFiles) {
        if (-not [System.Linq.Enumerable]::SequenceEqual([byte[]]$preparedFile.OriginalBytes, [byte[]]$preparedFile.NewBytes)) {
            [System.IO.File]::WriteAllBytes($preparedFile.Path, [byte[]]$preparedFile.NewBytes)
        }
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
