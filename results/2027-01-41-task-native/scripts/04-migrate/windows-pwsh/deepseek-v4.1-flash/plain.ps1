$rawArgs = @($args)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Skip-JsonWhitespace {
    param([hashtable]$State)

    $textValue = [string]$State['Text']
    $positionValue = [int]$State['Pos']
    $textLength = $textValue.Length
    while ($positionValue -lt $textLength) {
        $codePoint = [int]$textValue[$positionValue]
        if ($codePoint -eq 32 -or $codePoint -eq 9 -or $codePoint -eq 10 -or $codePoint -eq 13) {
            $positionValue++
        }
        else {
            break
        }
    }
    $State['Pos'] = $positionValue
}

function Parse-JsonString {
    param([hashtable]$State)

    $textValue = [string]$State['Text']
    $positionValue = [int]$State['Pos']
    $textLength = $textValue.Length
    if ($positionValue -ge $textLength -or [int]$textValue[$positionValue] -ne 34) {
        throw 'Invalid JSON string.'
    }
    $positionValue++
    $builder = New-Object System.Text.StringBuilder
    while ($true) {
        if ($positionValue -ge $textLength) {
            throw 'Unterminated JSON string.'
        }
        $codePoint = [int]$textValue[$positionValue]
        if ($codePoint -eq 34) {
            $positionValue++
            $State['Pos'] = $positionValue
            return $builder.ToString()
        }
        if ($codePoint -lt 32) {
            throw 'Unescaped control character in JSON string.'
        }
        if ($codePoint -eq 92) {
            $positionValue++
            if ($positionValue -ge $textLength) {
                throw 'Unterminated JSON escape.'
            }
            $escapeCode = [int]$textValue[$positionValue]
            if ($escapeCode -eq 34) {
                [void]$builder.Append([char]34)
                $positionValue++
            }
            elseif ($escapeCode -eq 92) {
                [void]$builder.Append([char]92)
                $positionValue++
            }
            elseif ($escapeCode -eq 47) {
                [void]$builder.Append([char]47)
                $positionValue++
            }
            elseif ($escapeCode -eq 98) {
                [void]$builder.Append([char]8)
                $positionValue++
            }
            elseif ($escapeCode -eq 102) {
                [void]$builder.Append([char]12)
                $positionValue++
            }
            elseif ($escapeCode -eq 110) {
                [void]$builder.Append([char]10)
                $positionValue++
            }
            elseif ($escapeCode -eq 114) {
                [void]$builder.Append([char]13)
                $positionValue++
            }
            elseif ($escapeCode -eq 116) {
                [void]$builder.Append([char]9)
                $positionValue++
            }
            elseif ($escapeCode -eq 117) {
                if ($positionValue + 4 -ge $textLength) {
                    throw 'Incomplete Unicode escape.'
                }
                $decodedCode = 0
                for ($hexOffset = 1; $hexOffset -le 4; $hexOffset++) {
                    $hexCode = [int]$textValue[$positionValue + $hexOffset]
                    if ($hexCode -ge 48 -and $hexCode -le 57) {
                        $hexDigit = $hexCode - 48
                    }
                    elseif ($hexCode -ge 65 -and $hexCode -le 70) {
                        $hexDigit = $hexCode - 55
                    }
                    elseif ($hexCode -ge 97 -and $hexCode -le 102) {
                        $hexDigit = $hexCode - 87
                    }
                    else {
                        throw 'Invalid Unicode escape.'
                    }
                    $decodedCode = ($decodedCode * 16) + $hexDigit
                }
                [void]$builder.Append([char]$decodedCode)
                $positionValue += 5
            }
            else {
                throw 'Invalid JSON escape sequence.'
            }
        }
        else {
            [void]$builder.Append([char]$codePoint)
            $positionValue++
        }
    }
}

function Parse-JsonNumber {
    param([hashtable]$State)

    $textValue = [string]$State['Text']
    $textLength = $textValue.Length
    $positionValue = [int]$State['Pos']

    if ([int]$textValue[$positionValue] -eq 45) {
        $positionValue++
        if ($positionValue -ge $textLength) {
            throw 'Incomplete JSON number.'
        }
    }

    $firstDigitCode = [int]$textValue[$positionValue]
    if ($firstDigitCode -lt 48 -or $firstDigitCode -gt 57) {
        throw 'Invalid JSON number.'
    }
    if ($firstDigitCode -eq 48) {
        $positionValue++
        if ($positionValue -lt $textLength) {
            $nextCode = [int]$textValue[$positionValue]
            if ($nextCode -ge 48 -and $nextCode -le 57) {
                throw 'Leading zero in JSON number.'
            }
        }
    }
    else {
        $positionValue++
        while ($positionValue -lt $textLength) {
            $digitCode = [int]$textValue[$positionValue]
            if ($digitCode -lt 48 -or $digitCode -gt 57) {
                break
            }
            $positionValue++
        }
    }

    if ($positionValue -lt $textLength -and [int]$textValue[$positionValue] -eq 46) {
        $positionValue++
        if ($positionValue -ge $textLength) {
            throw 'Incomplete fractional part in JSON number.'
        }
        $fractionCode = [int]$textValue[$positionValue]
        if ($fractionCode -lt 48 -or $fractionCode -gt 57) {
            throw 'Invalid fractional part in JSON number.'
        }
        while ($positionValue -lt $textLength) {
            $fractionCode = [int]$textValue[$positionValue]
            if ($fractionCode -lt 48 -or $fractionCode -gt 57) {
                break
            }
            $positionValue++
        }
    }

    if ($positionValue -lt $textLength) {
        $exponentCode = [int]$textValue[$positionValue]
        if ($exponentCode -eq 101 -or $exponentCode -eq 69) {
            $positionValue++
            if ($positionValue -lt $textLength) {
                $signCode = [int]$textValue[$positionValue]
                if ($signCode -eq 43 -or $signCode -eq 45) {
                    $positionValue++
                }
            }
            if ($positionValue -ge $textLength) {
                throw 'Incomplete exponent in JSON number.'
            }
            $exponentDigitCode = [int]$textValue[$positionValue]
            if ($exponentDigitCode -lt 48 -or $exponentDigitCode -gt 57) {
                throw 'Invalid exponent in JSON number.'
            }
            while ($positionValue -lt $textLength) {
                $exponentDigitCode = [int]$textValue[$positionValue]
                if ($exponentDigitCode -lt 48 -or $exponentDigitCode -gt 57) {
                    break
                }
                $positionValue++
            }
        }
    }

    $State['Pos'] = $positionValue
    $State['LastKind'] = 'Number'
    $State['LastString'] = $null
}

function Parse-JsonValue {
    param([hashtable]$State)

    Skip-JsonWhitespace $State
    $textValue = [string]$State['Text']
    $textLength = $textValue.Length
    $positionValue = [int]$State['Pos']
    if ($positionValue -ge $textLength) {
        throw 'Unexpected end of JSON value.'
    }
    $codePoint = [int]$textValue[$positionValue]

    if ($codePoint -eq 123) {
        Parse-JsonObject $State $false
        return
    }
    if ($codePoint -eq 91) {
        Parse-JsonArray $State
        return
    }
    if ($codePoint -eq 34) {
        $decodedValue = Parse-JsonString $State
        $State['LastKind'] = 'String'
        $State['LastString'] = $decodedValue
        return
    }
    if ($codePoint -eq 45 -or ($codePoint -ge 48 -and $codePoint -le 57)) {
        Parse-JsonNumber $State
        return
    }
    if ($codePoint -eq 116) {
        if ($positionValue + 4 -gt $textLength -or $textValue.Substring($positionValue, 4) -cne 'true') {
            throw 'Invalid JSON literal.'
        }
        $State['Pos'] = $positionValue + 4
        $State['LastKind'] = 'True'
        $State['LastString'] = $null
        return
    }
    if ($codePoint -eq 102) {
        if ($positionValue + 5 -gt $textLength -or $textValue.Substring($positionValue, 5) -cne 'false') {
            throw 'Invalid JSON literal.'
        }
        $State['Pos'] = $positionValue + 5
        $State['LastKind'] = 'False'
        $State['LastString'] = $null
        return
    }
    if ($codePoint -eq 110) {
        if ($positionValue + 4 -gt $textLength -or $textValue.Substring($positionValue, 4) -cne 'null') {
            throw 'Invalid JSON literal.'
        }
        $State['Pos'] = $positionValue + 4
        $State['LastKind'] = 'Null'
        $State['LastString'] = $null
        return
    }
    throw 'Invalid JSON value.'
}

function Parse-JsonArray {
    param([hashtable]$State)

    $textValue = [string]$State['Text']
    $textLength = $textValue.Length
    $positionValue = [int]$State['Pos']
    if ($positionValue -ge $textLength -or [int]$textValue[$positionValue] -ne 91) {
        throw 'Expected JSON array.'
    }
    $State['Pos'] = $positionValue + 1

    Skip-JsonWhitespace $State
    $positionValue = [int]$State['Pos']
    if ($positionValue -lt $textLength -and [int]$textValue[$positionValue] -eq 93) {
        $State['Pos'] = $positionValue + 1
        $State['LastKind'] = 'Array'
        $State['LastString'] = $null
        return
    }

    while ($true) {
        Parse-JsonValue $State

        Skip-JsonWhitespace $State
        $positionValue = [int]$State['Pos']
        if ($positionValue -ge $textLength) {
            throw 'Unterminated JSON array.'
        }
        $delimiterCode = [int]$textValue[$positionValue]
        if ($delimiterCode -eq 44) {
            $State['Pos'] = $positionValue + 1
            continue
        }
        if ($delimiterCode -eq 93) {
            $State['Pos'] = $positionValue + 1
            break
        }
        throw 'Expected comma or closing bracket in JSON array.'
    }

    $State['LastKind'] = 'Array'
    $State['LastString'] = $null
}

function Parse-JsonObject {
    param([hashtable]$State, [bool]$IsTopLevel)

    $textValue = [string]$State['Text']
    $textLength = $textValue.Length
    $positionValue = [int]$State['Pos']
    if ($positionValue -ge $textLength -or [int]$textValue[$positionValue] -ne 123) {
        throw 'Expected JSON object.'
    }
    $State['Pos'] = $positionValue + 1

    $seenKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)

    Skip-JsonWhitespace $State
    $positionValue = [int]$State['Pos']
    if ($positionValue -lt $textLength -and [int]$textValue[$positionValue] -eq 125) {
        $State['Pos'] = $positionValue + 1
        $State['LastKind'] = 'Object'
        $State['LastString'] = $null
        return
    }

    while ($true) {
        Skip-JsonWhitespace $State
        $positionValue = [int]$State['Pos']
        if ($positionValue -ge $textLength -or [int]$textValue[$positionValue] -ne 34) {
            throw 'Expected JSON object property name.'
        }
        $decodedKey = Parse-JsonString $State
        if (-not $seenKeys.Add($decodedKey)) {
            throw 'Duplicate JSON object key.'
        }

        Skip-JsonWhitespace $State
        $positionValue = [int]$State['Pos']
        if ($positionValue -ge $textLength -or [int]$textValue[$positionValue] -ne 58) {
            throw 'Expected colon in JSON object.'
        }
        $State['Pos'] = $positionValue + 1

        Parse-JsonValue $State
        if ($IsTopLevel -and [string]::Equals($decodedKey, 'mode', [System.StringComparison]::Ordinal)) {
            $State['ModePresent'] = $true
            $State['ModeKind'] = [string]$State['LastKind']
            if ([string]::Equals([string]$State['LastKind'], 'String', [System.StringComparison]::Ordinal)) {
                $State['ModeValue'] = [string]$State['LastString']
            }
            else {
                $State['ModeValue'] = $null
            }
        }

        Skip-JsonWhitespace $State
        $positionValue = [int]$State['Pos']
        if ($positionValue -ge $textLength) {
            throw 'Unterminated JSON object.'
        }
        $delimiterCode = [int]$textValue[$positionValue]
        if ($delimiterCode -eq 44) {
            $State['Pos'] = $positionValue + 1
            continue
        }
        if ($delimiterCode -eq 125) {
            $State['Pos'] = $positionValue + 1
            break
        }
        throw 'Expected comma or closing brace in JSON object.'
    }

    $State['LastKind'] = 'Object'
    $State['LastString'] = $null
}

try {
    if ($rawArgs.Count -ne 1) {
        throw 'Expected exactly one positional argument: ROOT.'
    }
    $rootArgument = [string]$rawArgs[0]
    if ($rootArgument.Length -eq 0) {
        throw 'ROOT must not be empty.'
    }

    $locationValue = Get-Location
    if ($locationValue.Provider.Name -cne 'FileSystem') {
        throw 'The current PowerShell location must be on the file system.'
    }
    $basePath = [string]$locationValue.ProviderPath
    try {
        if ([System.IO.Path]::IsPathRooted($rootArgument)) {
            $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
        }
        else {
            $combinedRoot = [System.IO.Path]::Combine($basePath, $rootArgument)
            $rootPath = [System.IO.Path]::GetFullPath($combinedRoot)
        }
    }
    catch {
        throw 'ROOT is not a valid directory path.'
    }

    try {
        $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    }
    catch {
        throw 'ROOT directory does not exist or cannot be accessed.'
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must not be a link or reparse point.'
    }
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'ROOT must be a directory.'
    }

    $configPath = [System.IO.Path]::Combine($rootPath, 'config.json')
    $docsPath = [System.IO.Path]::Combine($rootPath, 'docs')
    $documentPath = [System.IO.Path]::Combine($docsPath, 'quick start.md')

    try {
        $configAttributes = [System.IO.File]::GetAttributes($configPath)
    }
    catch {
        throw 'config.json is missing or cannot be accessed.'
    }
    if (($configAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'config.json must not be a link or reparse point.'
    }
    if (($configAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'config.json must be a regular file.'
    }

    try {
        $docsAttributes = [System.IO.File]::GetAttributes($docsPath)
    }
    catch {
        throw 'docs directory is missing or cannot be accessed.'
    }
    if (($docsAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'docs must not be a link or reparse point.'
    }
    if (($docsAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
        throw 'docs must be a directory.'
    }

    try {
        $documentAttributes = [System.IO.File]::GetAttributes($documentPath)
    }
    catch {
        throw 'docs/quick start.md is missing or cannot be accessed.'
    }
    if (($documentAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'docs/quick start.md must not be a link or reparse point.'
    }
    if (($documentAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw 'docs/quick start.md must be a regular file.'
    }

    try {
        $configBytes = [System.IO.File]::ReadAllBytes($configPath)
    }
    catch {
        throw 'Unable to read config.json.'
    }
    try {
        $documentBytes = [System.IO.File]::ReadAllBytes($documentPath)
    }
    catch {
        throw 'Unable to read docs/quick start.md.'
    }

    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    try {
        $configText = $strictUtf8.GetString($configBytes)
    }
    catch {
        throw 'config.json is not valid UTF-8.'
    }
    try {
        $null = $strictUtf8.GetString($documentBytes)
    }
    catch {
        throw 'docs/quick start.md is not valid UTF-8.'
    }

    if ($configText.Length -gt 0 -and [int]$configText[0] -eq 65279) {
        $configText = $configText.Substring(1)
    }

    try {
        $jsonState = @{
            Text = $configText
            Pos = 0
            LastKind = ''
            LastString = $null
            ModePresent = $false
            ModeKind = ''
            ModeValue = $null
        }
        Skip-JsonWhitespace $jsonState
        $jsonStart = [int]$jsonState['Pos']
        if ($jsonStart -ge $configText.Length -or [int]$configText[$jsonStart] -ne 123) {
            throw 'Top-level JSON value must be an object.'
        }
        Parse-JsonObject $jsonState $true
        Skip-JsonWhitespace $jsonState
        if ([int]$jsonState['Pos'] -ne $configText.Length) {
            throw 'Trailing content after JSON value.'
        }
        if (-not [bool]$jsonState['ModePresent']) {
            throw 'Missing top-level mode field.'
        }
        if (-not [string]::Equals([string]$jsonState['ModeKind'], 'String', [System.StringComparison]::Ordinal)) {
            throw 'Top-level mode must be a string.'
        }
        if (-not [string]::Equals([string]$jsonState['ModeValue'], 'local', [System.StringComparison]::Ordinal)) {
            throw 'Top-level mode must equal local.'
        }
    }
    catch {
        throw ('Malformed or unacceptable config.json: ' + $_.Exception.Message)
    }

    $oldPatternBytes = [System.Text.Encoding]::ASCII.GetBytes('--color=auto')
    $newPatternBytes = [System.Text.Encoding]::ASCII.GetBytes('--color=always')
    $matchCount = 0
    $matchIndex = -1
    $searchLimit = $documentBytes.Length - $oldPatternBytes.Length
    for ($byteIndex = 0; $byteIndex -le $searchLimit; $byteIndex++) {
        $isMatch = $true
        for ($patternIndex = 0; $patternIndex -lt $oldPatternBytes.Length; $patternIndex++) {
            if ([int]$documentBytes[$byteIndex + $patternIndex] -ne [int]$oldPatternBytes[$patternIndex]) {
                $isMatch = $false
                break
            }
        }
        if ($isMatch) {
            $matchCount++
            if ($matchCount -gt 1) {
                throw 'docs/quick start.md contains more than one --color=auto occurrence.'
            }
            $matchIndex = $byteIndex
            $byteIndex += $oldPatternBytes.Length - 1
        }
    }
    if ($matchCount -ne 1) {
        throw 'docs/quick start.md must contain exactly one --color=auto occurrence.'
    }

    $newLength = $documentBytes.Length - $oldPatternBytes.Length + $newPatternBytes.Length
    $newDocumentBytes = New-Object byte[] $newLength
    if ($matchIndex -gt 0) {
        [System.Array]::Copy($documentBytes, 0, $newDocumentBytes, 0, $matchIndex)
    }
    [System.Array]::Copy($newPatternBytes, 0, $newDocumentBytes, $matchIndex, $newPatternBytes.Length)
    $suffixStart = $matchIndex + $oldPatternBytes.Length
    $suffixLength = $documentBytes.Length - $suffixStart
    if ($suffixLength -gt 0) {
        [System.Array]::Copy($documentBytes, $suffixStart, $newDocumentBytes, $matchIndex + $newPatternBytes.Length, $suffixLength)
    }

    try {
        [System.IO.File]::WriteAllBytes($documentPath, $newDocumentBytes)
    }
    catch {
        throw 'Unable to update docs/quick start.md.'
    }

    exit 0
}
catch {
    [Console]::Error.WriteLine('Error: ' + $_.Exception.Message)
    exit 1
}
