function Skip-JsonWhitespace {
    param([string]$Text, [ref]$Position)
    while ($Position.Value -lt $Text.Length) {
        $codePoint = [int][char]$Text[$Position.Value]
        if ($codePoint -eq 32 -or $codePoint -eq 9 -or $codePoint -eq 10 -or $codePoint -eq 13) {
            $Position.Value = $Position.Value + 1
        } else {
            break
        }
    }
}

function Test-AsciiDigit {
    param([char]$Character)
    $numericCode = [int]$Character
    return ($numericCode -ge 48 -and $numericCode -le 57)
}

function Read-JsonStringToken {
    param([string]$Text, [ref]$Position)
    if ($Position.Value -ge $Text.Length -or [char]$Text[$Position.Value] -ne '"') { return $false }
    $Position.Value = $Position.Value + 1
    while ($Position.Value -lt $Text.Length) {
        $currentChar = [char]$Text[$Position.Value]
        $charCode = [int]$currentChar
        if ($currentChar -eq '"') {
            $Position.Value = $Position.Value + 1
            return $true
        }
        if ($currentChar -eq '\') {
            $Position.Value = $Position.Value + 1
            if ($Position.Value -ge $Text.Length) { return $false }
            $escapeChar = [char]$Text[$Position.Value]
            if ($escapeChar -eq 'u') {
                $Position.Value = $Position.Value + 1
                for ($hexIndex = 0; $hexIndex -lt 4; $hexIndex++) {
                    if ($Position.Value -ge $Text.Length) { return $false }
                    $hexCode = [int][char]$Text[$Position.Value]
                    $isHex = (($hexCode -ge 48 -and $hexCode -le 57) -or ($hexCode -ge 65 -and $hexCode -le 70) -or ($hexCode -ge 97 -and $hexCode -le 102))
                    if (-not $isHex) { return $false }
                    $Position.Value = $Position.Value + 1
                }
            } elseif ($escapeChar -eq '"' -or $escapeChar -eq '\' -or $escapeChar -eq '/' -or $escapeChar -eq 'b' -or $escapeChar -eq 'f' -or $escapeChar -eq 'n' -or $escapeChar -eq 'r' -or $escapeChar -eq 't') {
                $Position.Value = $Position.Value + 1
            } else {
                return $false
            }
        } else {
            if ($charCode -lt 32) { return $false }
            $Position.Value = $Position.Value + 1
        }
    }
    return $false
}

function Read-JsonNumberToken {
    param([string]$Text, [ref]$Position)
    if ($Position.Value -lt $Text.Length -and [char]$Text[$Position.Value] -eq '-') {
        $Position.Value = $Position.Value + 1
    }
    if ($Position.Value -ge $Text.Length) { return $false }
    if ([char]$Text[$Position.Value] -eq '0') {
        $Position.Value = $Position.Value + 1
        if ($Position.Value -lt $Text.Length -and (Test-AsciiDigit ([char]$Text[$Position.Value]))) { return $false }
    } elseif ((Test-AsciiDigit ([char]$Text[$Position.Value])) -and [char]$Text[$Position.Value] -ne '0') {
        while ($Position.Value -lt $Text.Length -and (Test-AsciiDigit ([char]$Text[$Position.Value]))) {
            $Position.Value = $Position.Value + 1
        }
    } else {
        return $false
    }
    if ($Position.Value -lt $Text.Length -and [char]$Text[$Position.Value] -eq '.') {
        $Position.Value = $Position.Value + 1
        if ($Position.Value -ge $Text.Length -or -not (Test-AsciiDigit ([char]$Text[$Position.Value]))) { return $false }
        while ($Position.Value -lt $Text.Length -and (Test-AsciiDigit ([char]$Text[$Position.Value]))) {
            $Position.Value = $Position.Value + 1
        }
    }
    if ($Position.Value -lt $Text.Length -and ([char]$Text[$Position.Value] -eq 'e' -or [char]$Text[$Position.Value] -eq 'E')) {
        $Position.Value = $Position.Value + 1
        if ($Position.Value -lt $Text.Length -and ([char]$Text[$Position.Value] -eq '+' -or [char]$Text[$Position.Value] -eq '-')) {
            $Position.Value = $Position.Value + 1
        }
        if ($Position.Value -ge $Text.Length -or -not (Test-AsciiDigit ([char]$Text[$Position.Value]))) { return $false }
        while ($Position.Value -lt $Text.Length -and (Test-AsciiDigit ([char]$Text[$Position.Value]))) {
            $Position.Value = $Position.Value + 1
        }
    }
    return $true
}

function Read-JsonValueToken {
    param([string]$Text, [ref]$Position)
    Skip-JsonWhitespace $Text $Position
    if ($Position.Value -ge $Text.Length) { return $false }
    $currentChar = [char]$Text[$Position.Value]
    if ($currentChar -eq '"') { return (Read-JsonStringToken $Text $Position) }
    if ($currentChar -eq '{') {
        $Position.Value = $Position.Value + 1
        Skip-JsonWhitespace $Text $Position
        if ($Position.Value -lt $Text.Length -and [char]$Text[$Position.Value] -eq '}') {
            $Position.Value = $Position.Value + 1
            return $true
        }
        while ($true) {
            Skip-JsonWhitespace $Text $Position
            if (-not (Read-JsonStringToken $Text $Position)) { return $false }
            Skip-JsonWhitespace $Text $Position
            if ($Position.Value -ge $Text.Length -or [char]$Text[$Position.Value] -ne ':') { return $false }
            $Position.Value = $Position.Value + 1
            if (-not (Read-JsonValueToken $Text $Position)) { return $false }
            Skip-JsonWhitespace $Text $Position
            if ($Position.Value -ge $Text.Length) { return $false }
            if ([char]$Text[$Position.Value] -eq '}') {
                $Position.Value = $Position.Value + 1
                return $true
            }
            if ([char]$Text[$Position.Value] -ne ',') { return $false }
            $Position.Value = $Position.Value + 1
        }
    }
    if ($currentChar -eq '[') {
        $Position.Value = $Position.Value + 1
        Skip-JsonWhitespace $Text $Position
        if ($Position.Value -lt $Text.Length -and [char]$Text[$Position.Value] -eq ']') {
            $Position.Value = $Position.Value + 1
            return $true
        }
        while ($true) {
            if (-not (Read-JsonValueToken $Text $Position)) { return $false }
            Skip-JsonWhitespace $Text $Position
            if ($Position.Value -ge $Text.Length) { return $false }
            if ([char]$Text[$Position.Value] -eq ']') {
                $Position.Value = $Position.Value + 1
                return $true
            }
            if ([char]$Text[$Position.Value] -ne ',') { return $false }
            $Position.Value = $Position.Value + 1
        }
    }
    foreach ($literal in @('true', 'false', 'null')) {
        if ($Position.Value + $literal.Length -le $Text.Length -and [string]::CompareOrdinal($Text, $Position.Value, $literal, 0, $literal.Length) -eq 0) {
            $Position.Value = $Position.Value + $literal.Length
            return $true
        }
    }
    return (Read-JsonNumberToken $Text $Position)
}

function Test-StrictJsonText {
    param([string]$Text)
    $positionValue = 0
    Skip-JsonWhitespace $Text ([ref]$positionValue)
    if (-not (Read-JsonValueToken $Text ([ref]$positionValue))) { return $false }
    Skip-JsonWhitespace $Text ([ref]$positionValue)
    return ($positionValue -eq $Text.Length)
}

function Replace-JsonNumbersWithZero {
    param([string]$Text)
    $builder = New-Object System.Text.StringBuilder
    $positionValue = 0
    $insideString = $false
    $escapedCharacter = $false
    while ($positionValue -lt $Text.Length) {
        $currentChar = [char]$Text[$positionValue]
        if ($insideString) {
            [void]$builder.Append($currentChar)
            if ($escapedCharacter) {
                $escapedCharacter = $false
            } elseif ($currentChar -eq '\\') {
                $escapedCharacter = $true
            } elseif ($currentChar -eq '"') {
                $insideString = $false
            }
            $positionValue++
        } elseif ($currentChar -eq '"') {
            $insideString = $true
            [void]$builder.Append($currentChar)
            $positionValue++
        } elseif ($currentChar -eq '-' -or (Test-AsciiDigit $currentChar)) {
            if (-not (Read-JsonNumberToken $Text ([ref]$positionValue))) { throw 'Invalid JSON number.' }
            [void]$builder.Append('0')
        } else {
            [void]$builder.Append($currentChar)
            $positionValue++
        }
    }
    return $builder.ToString()
}

function Read-JsonDocument {
    param([string]$LiteralPath, [System.Web.Script.Serialization.JavaScriptSerializer]$JsonSerializer, [System.Text.UTF8Encoding]$Utf8Strict)
    if (-not [System.IO.File]::Exists($LiteralPath)) { throw "Required file is missing: $LiteralPath" }
    $rawBytes = [System.IO.File]::ReadAllBytes($LiteralPath)
    $jsonText = $Utf8Strict.GetString($rawBytes)
    if ($jsonText.Length -gt 0 -and [int][char]$jsonText[0] -eq 65279) { $jsonText = $jsonText.Substring(1) }
    if (-not (Test-StrictJsonText $jsonText)) { throw "Malformed JSON: $LiteralPath" }
    $jsonTextForParsing = Replace-JsonNumbersWithZero $jsonText
    try {
        return ,($JsonSerializer.DeserializeObject($jsonTextForParsing))
    } catch {
        throw "Malformed JSON: $LiteralPath"
    }
}

function Get-ExactJsonField {
    param([System.Collections.IDictionary]$JsonObject, [string]$FieldName, [ref]$FieldValue)
    foreach ($propertyKey in $JsonObject.Keys) {
        if ([string]::Equals([string]$propertyKey, $FieldName, [System.StringComparison]::Ordinal)) {
            $FieldValue.Value = $JsonObject[$propertyKey]
            return $true
        }
    }
    return $false
}

try {
    if ($args.Count -ne 1 -or [string]::IsNullOrEmpty([string]$args[0])) {
        throw 'Expected exactly one nonempty ROOT directory argument.'
    }
    $rootDirectory = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootDirectory)) { throw "ROOT is not a directory: $rootDirectory" }

    Add-Type -AssemblyName System.Web.Extensions -ErrorAction Stop
    $jsonSerializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $jsonSerializer.MaxJsonLength = [int]::MaxValue
    $jsonSerializer.RecursionLimit = 10000
    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)

    $policyPath = [System.IO.Path]::Combine($rootDirectory, 'policy.json')
    $policyObject = Read-JsonDocument $policyPath $jsonSerializer $utf8Strict
    if (-not ($policyObject -is [System.Collections.IDictionary])) { throw 'policy.json must contain a top-level JSON object.' }
    $enabledValue = $null
    if (-not (Get-ExactJsonField $policyObject 'enabled' ([ref]$enabledValue))) { throw 'policy.json is missing the enabled field.' }
    if (-not ($enabledValue -is [bool])) { throw 'policy.json enabled must be a boolean.' }
    if (-not $enabledValue) { exit 0 }

    $selectedName = $null
    foreach ($sourceName in @('primary', 'backup')) {
        $healthPath = [System.IO.Path]::Combine($rootDirectory, ($sourceName + '.json'))
        $healthObject = Read-JsonDocument $healthPath $jsonSerializer $utf8Strict
        if (-not ($healthObject -is [System.Collections.IDictionary])) { throw "$sourceName.json must contain a top-level JSON object." }
        $healthyValue = $null
        if (-not (Get-ExactJsonField $healthObject 'healthy' ([ref]$healthyValue))) { throw "$sourceName.json is missing the healthy field." }
        if (-not ($healthyValue -is [bool])) { throw "$sourceName.json healthy must be a boolean." }
        if ($healthyValue) {
            $selectedName = $sourceName
            break
        }
    }
    if ($null -eq $selectedName) { throw 'Neither primary nor backup is healthy.' }

    $selectedDirectory = [System.IO.Path]::Combine($rootDirectory, $selectedName)
    if (-not [System.IO.Directory]::Exists($selectedDirectory)) { throw "Selected source directory is missing: $selectedDirectory" }
    $liveSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $liveNames = New-Object 'System.Collections.Generic.List[string]'
    foreach ($filePath in [System.IO.Directory]::GetFiles($selectedDirectory)) {
        $extension = [System.IO.Path]::GetExtension($filePath)
        if (-not [string]::Equals($extension, '.json', [System.StringComparison]::Ordinal)) { continue }
        $routeObject = Read-JsonDocument $filePath $jsonSerializer $utf8Strict
        if (-not ($routeObject -is [System.Collections.IDictionary])) { throw "Route file must contain a top-level JSON object: $filePath" }
        $liveValue = $null
        if (-not (Get-ExactJsonField $routeObject 'live' ([ref]$liveValue))) { throw "Route file is missing the live field: $filePath" }
        if (-not ($liveValue -is [bool])) { throw "Route file live must be a boolean: $filePath" }
        $nameValue = $null
        if (-not (Get-ExactJsonField $routeObject 'name' ([ref]$nameValue))) { throw "Route file is missing the name field: $filePath" }
        if (-not ($nameValue -is [string]) -or $nameValue.Length -eq 0) { throw "Route file name must be a nonempty string: $filePath" }
        if ($liveValue -and $liveSet.Add($nameValue)) { $liveNames.Add($nameValue) }
    }

    $routeArray = $liveNames.ToArray()
    [System.Array]::Sort($routeArray, [System.StringComparer]::Ordinal)
    $routesJson = $jsonSerializer.Serialize($routeArray)
    $routesPath = [System.IO.Path]::Combine($rootDirectory, 'routes.json')
    if ([System.IO.Directory]::Exists($routesPath)) { throw "Output path is a directory: $routesPath" }
    $utf8Output = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllBytes($routesPath, $utf8Output.GetBytes($routesJson))
    exit 0
} catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
