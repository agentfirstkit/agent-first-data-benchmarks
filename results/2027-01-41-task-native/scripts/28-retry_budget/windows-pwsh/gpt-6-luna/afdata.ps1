$ErrorActionPreference = 'Stop'

function Get-AttemptsSpan {
    param([string]$JsonText, [int]$InitialPosition)

    $cursor = $InitialPosition
    $textLength = $JsonText.Length
    $attemptsStart = -1
    $attemptsLength = 0
    $attemptsToken = $null

    while ($cursor -lt $textLength -and ([int][char]$JsonText[$cursor] -in 9, 10, 13, 32)) {
        $cursor++
    }
    if ($cursor -ge $textLength -or $JsonText[$cursor] -ne '{') { throw 'worker.json is not a JSON object.' }
    $cursor++

    while ($true) {
        while ($cursor -lt $textLength -and ([int][char]$JsonText[$cursor] -in 9, 10, 13, 32)) { $cursor++ }
        if ($cursor -lt $textLength -and $JsonText[$cursor] -eq '}') { break }
        if ($cursor -ge $textLength -or $JsonText[$cursor] -ne '"') { throw 'Invalid JSON object key.' }

        $cursor++
        $keyBuilder = New-Object System.Text.StringBuilder
        $keyClosed = $false
        while ($cursor -lt $textLength) {
            $keyChar = $JsonText[$cursor]
            $cursor++
            if ($keyChar -eq '"') { $keyClosed = $true; break }
            if ($keyChar -ne '\') { [void]$keyBuilder.Append($keyChar); continue }
            if ($cursor -ge $textLength) { throw 'Invalid JSON key escape.' }
            $escapeChar = $JsonText[$cursor]
            $cursor++
            switch ([string]$escapeChar) {
                '"' { [void]$keyBuilder.Append('"') }
                '\' { [void]$keyBuilder.Append('\') }
                '/' { [void]$keyBuilder.Append('/') }
                'b' { [void]$keyBuilder.Append([char]8) }
                'f' { [void]$keyBuilder.Append([char]12) }
                'n' { [void]$keyBuilder.Append([char]10) }
                'r' { [void]$keyBuilder.Append([char]13) }
                't' { [void]$keyBuilder.Append([char]9) }
                'u' {
                    if ($cursor + 4 -gt $textLength) { throw 'Invalid Unicode escape in JSON key.' }
                    $hexText = $JsonText.Substring($cursor, 4)
                    $hexValue = 0
                    if (-not [int]::TryParse($hexText, [Globalization.NumberStyles]::HexNumber, [Globalization.CultureInfo]::InvariantCulture, [ref]$hexValue)) { throw 'Invalid Unicode escape in JSON key.' }
                    if ($hexValue -gt 127) { throw 'JSON key is not ASCII.' }
                    [void]$keyBuilder.Append([char]$hexValue)
                    $cursor += 4
                }
                default { throw 'Invalid JSON key escape.' }
            }
        }
        if (-not $keyClosed) { throw 'Unterminated JSON key.' }

        while ($cursor -lt $textLength -and ([int][char]$JsonText[$cursor] -in 9, 10, 13, 32)) { $cursor++ }
        if ($cursor -ge $textLength -or $JsonText[$cursor] -ne ':') { throw 'Invalid JSON object member.' }
        $cursor++
        while ($cursor -lt $textLength -and ([int][char]$JsonText[$cursor] -in 9, 10, 13, 32)) { $cursor++ }

        $valueStart = $cursor
        if ($cursor -lt $textLength -and $JsonText[$cursor] -eq '"') {
            $cursor++
            $valueClosed = $false
            while ($cursor -lt $textLength) {
                $valueChar = $JsonText[$cursor]
                $cursor++
                if ($valueChar -eq '\') {
                    if ($cursor -ge $textLength) { throw 'Invalid JSON string escape.' }
                    $cursor++
                } elseif ($valueChar -eq '"') {
                    $valueClosed = $true
                    break
                }
            }
            if (-not $valueClosed) { throw 'Unterminated JSON string value.' }
        } else {
            while ($cursor -lt $textLength -and $JsonText[$cursor] -ne ',' -and $JsonText[$cursor] -ne '}' -and ([int][char]$JsonText[$cursor] -notin 9, 10, 13, 32)) { $cursor++ }
            if ($cursor -eq $valueStart) { throw 'Missing JSON value.' }
        }

        if ([string]$keyBuilder.ToString() -ceq 'attempts') {
            $attemptsStart = $valueStart
            $attemptsLength = $cursor - $valueStart
            $attemptsToken = $JsonText.Substring($valueStart, $attemptsLength)
        }

        while ($cursor -lt $textLength -and ([int][char]$JsonText[$cursor] -in 9, 10, 13, 32)) { $cursor++ }
        if ($cursor -lt $textLength -and $JsonText[$cursor] -eq ',') { $cursor++; continue }
        if ($cursor -lt $textLength -and $JsonText[$cursor] -eq '}') { break }
        throw 'Invalid JSON object separator.'
    }

    if ($attemptsStart -lt 0) { throw 'Missing attempts field.' }
    return [pscustomobject]@{ Start = $attemptsStart; Length = $attemptsLength; Token = $attemptsToken }
}

try {
    if ($args.Count -lt 1) { throw 'ROOT argument is required.' }
    $rootText = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootText)) { throw 'ROOT must name a directory.' }
    $rootFullPath = [IO.Path]::GetFullPath($rootText)
    if (-not [IO.Directory]::Exists($rootFullPath)) { throw 'ROOT directory does not exist.' }

    $workerPath = [IO.Path]::Combine($rootFullPath, 'worker.json')
    if (-not [IO.File]::Exists($workerPath)) { throw 'worker.json does not exist.' }
    $workerInfo = New-Object IO.FileInfo($workerPath)
    if (($workerInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'worker.json must not be a link.' }

    $activeOutput = @(& afdata read $workerPath '/active' --raw --require-type boolean)
    $afdataExit = $LASTEXITCODE
    if ($afdataExit -ne 0) { throw 'active is missing, invalid, or not a boolean.' }
    $activeText = [string]::Join('', [string[]]$activeOutput)
    if ($activeText -ceq 'false') { exit 0 }
    if ($activeText -cne 'true') { throw 'afdata returned an invalid active value.' }

    $attemptsOutput = @(& afdata read $workerPath '/attempts' --raw --require-type number)
    $afdataExit = $LASTEXITCODE
    if ($afdataExit -ne 0) { throw 'attempts is missing, invalid, or not a number.' }
    $attemptsText = [string]::Join('', [string[]]$attemptsOutput)

    [byte[]]$originalBytes = [IO.File]::ReadAllBytes($workerPath)
    $textEncoding = [Text.Encoding]::GetEncoding(28591)
    $jsonText = $textEncoding.GetString($originalBytes)
    $initialPosition = 0
    if ($originalBytes.Length -ge 3 -and $originalBytes[0] -eq 239 -and $originalBytes[1] -eq 187 -and $originalBytes[2] -eq 191) { $initialPosition = 3 }
    $attemptsSpan = Get-AttemptsSpan -JsonText $jsonText -InitialPosition $initialPosition
    if ($attemptsSpan.Token -cnotmatch '\A-?(?:0|[1-9][0-9]*)\z') { throw 'attempts must be a JSON integer without a fraction or exponent.' }
    if ($attemptsText -cne $attemptsSpan.Token) { throw 'afdata value did not match the attempts token.' }
    if ($attemptsText -ceq '6') { exit 0 }

    $setOutput = @(& afdata set $workerPath '/attempts' --json 6 --require-existing --require-type integer)
    $afdataExit = $LASTEXITCODE
    if ($afdataExit -ne 0) { throw 'afdata could not update attempts.' }
    $setText = [string]::Join('', [string[]]$setOutput)
    $setEvent = ConvertFrom-Json -InputObject $setText
    if ($null -eq $setEvent -or $setEvent.kind -cne 'result' -or $null -eq $setEvent.result -or -not $setEvent.result.changed) { throw 'afdata did not report an attempts update.' }
    exit 0
} catch {
    [Console]::Error.WriteLine('solution.ps1: invalid input or operation failed.')
    exit 1
}
