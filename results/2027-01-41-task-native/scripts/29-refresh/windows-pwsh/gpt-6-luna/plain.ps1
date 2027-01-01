# Standalone Windows PowerShell 5.1 recurring report generator.
# Positional arguments are read from $args so a ROOT beginning with '-' is safe.

function Skip-JsonWhitespace {
    while ($script:JsonIndex -lt $script:JsonText.Length) {
        $character = $script:JsonText[$script:JsonIndex]
        if ($character -eq [char]0x20 -or $character -eq [char]0x09 -or $character -eq [char]0x0A -or $character -eq [char]0x0D) {
            $script:JsonIndex++
        } else {
            break
        }
    }
}

function Read-StrictJsonString {
    if ($script:JsonIndex -ge $script:JsonText.Length -or $script:JsonText[$script:JsonIndex] -ne '"') {
        throw 'Invalid JSON string.'
    }
    $script:JsonIndex++
    while ($script:JsonIndex -lt $script:JsonText.Length) {
        $character = $script:JsonText[$script:JsonIndex]
        $code = [int]$character
        $script:JsonIndex++
        if ($character -eq '"') { return }
        if ($code -lt 0x20) { throw 'Unescaped control character in JSON string.' }
        if ($character -eq '\') {
            if ($script:JsonIndex -ge $script:JsonText.Length) { throw 'Incomplete JSON escape.' }
            $escape = $script:JsonText[$script:JsonIndex]
            $script:JsonIndex++
            if ($escape -eq '"' -or $escape -eq '\' -or $escape -eq '/' -or $escape -eq 'b' -or $escape -eq 'f' -or $escape -eq 'n' -or $escape -eq 'r' -or $escape -eq 't') {
                continue
            }
            if ($escape -ne 'u' -or $script:JsonIndex + 4 -gt $script:JsonText.Length) { throw 'Invalid JSON escape.' }
            for ($digitIndex = 0; $digitIndex -lt 4; $digitIndex++) {
                $hexCharacter = $script:JsonText[$script:JsonIndex + $digitIndex]
                if (-not ([int]$hexCharacter -ge 0x30 -and [int]$hexCharacter -le 0x39) -and
                    -not ([int]$hexCharacter -ge 0x41 -and [int]$hexCharacter -le 0x46) -and
                    -not ([int]$hexCharacter -ge 0x61 -and [int]$hexCharacter -le 0x66)) {
                    throw 'Invalid Unicode escape in JSON string.'
                }
            }
            $script:JsonIndex += 4
        }
    }
    throw 'Unterminated JSON string.'
}

function Read-StrictJsonValue {
    Skip-JsonWhitespace
    if ($script:JsonIndex -ge $script:JsonText.Length) { throw 'Missing JSON value.' }
    $character = $script:JsonText[$script:JsonIndex]

    if ($character -eq '"') {
        Read-StrictJsonString
        return
    }
    if ($character -eq '{') {
        $script:JsonIndex++
        Skip-JsonWhitespace
        if ($script:JsonIndex -lt $script:JsonText.Length -and $script:JsonText[$script:JsonIndex] -eq '}') {
            $script:JsonIndex++
            return
        }
        while ($true) {
            Skip-JsonWhitespace
            Read-StrictJsonString
            Skip-JsonWhitespace
            if ($script:JsonIndex -ge $script:JsonText.Length -or $script:JsonText[$script:JsonIndex] -ne ':') { throw 'Expected colon in JSON object.' }
            $script:JsonIndex++
            Read-StrictJsonValue
            Skip-JsonWhitespace
            if ($script:JsonIndex -ge $script:JsonText.Length) { throw 'Unterminated JSON object.' }
            if ($script:JsonText[$script:JsonIndex] -eq '}') {
                $script:JsonIndex++
                return
            }
            if ($script:JsonText[$script:JsonIndex] -ne ',') { throw 'Expected comma in JSON object.' }
            $script:JsonIndex++
        }
    }
    if ($character -eq '[') {
        $script:JsonIndex++
        Skip-JsonWhitespace
        if ($script:JsonIndex -lt $script:JsonText.Length -and $script:JsonText[$script:JsonIndex] -eq ']') {
            $script:JsonIndex++
            return
        }
        while ($true) {
            Read-StrictJsonValue
            Skip-JsonWhitespace
            if ($script:JsonIndex -ge $script:JsonText.Length) { throw 'Unterminated JSON array.' }
            if ($script:JsonText[$script:JsonIndex] -eq ']') {
                $script:JsonIndex++
                return
            }
            if ($script:JsonText[$script:JsonIndex] -ne ',') { throw 'Expected comma in JSON array.' }
            $script:JsonIndex++
        }
    }

    foreach ($literal in @('true', 'false', 'null')) {
        if ($script:JsonText.Length - $script:JsonIndex -ge $literal.Length -and
            [string]::CompareOrdinal($script:JsonText, $script:JsonIndex, $literal, 0, $literal.Length) -eq 0) {
            $script:JsonIndex += $literal.Length
            return
        }
    }

    $numberStart = $script:JsonIndex
    if ($script:JsonText[$script:JsonIndex] -eq '-') {
        $script:JsonIndex++
        if ($script:JsonIndex -ge $script:JsonText.Length) { throw 'Invalid JSON number.' }
    }
    if ($script:JsonText[$script:JsonIndex] -eq '0') {
        $script:JsonIndex++
    } elseif ($script:JsonText[$script:JsonIndex] -ge '1' -and $script:JsonText[$script:JsonIndex] -le '9') {
        while ($script:JsonIndex -lt $script:JsonText.Length -and $script:JsonText[$script:JsonIndex] -ge '0' -and $script:JsonText[$script:JsonIndex] -le '9') { $script:JsonIndex++ }
    } else {
        throw 'Invalid JSON value.'
    }
    if ($script:JsonIndex -lt $script:JsonText.Length -and $script:JsonText[$script:JsonIndex] -eq '.') {
        $script:JsonIndex++
        $fractionStart = $script:JsonIndex
        while ($script:JsonIndex -lt $script:JsonText.Length -and $script:JsonText[$script:JsonIndex] -ge '0' -and $script:JsonText[$script:JsonIndex] -le '9') { $script:JsonIndex++ }
        if ($script:JsonIndex -eq $fractionStart) { throw 'Invalid JSON number fraction.' }
    }
    if ($script:JsonIndex -lt $script:JsonText.Length -and ($script:JsonText[$script:JsonIndex] -eq 'e' -or $script:JsonText[$script:JsonIndex] -eq 'E')) {
        $script:JsonIndex++
        if ($script:JsonIndex -lt $script:JsonText.Length -and ($script:JsonText[$script:JsonIndex] -eq '+' -or $script:JsonText[$script:JsonIndex] -eq '-')) { $script:JsonIndex++ }
        $exponentStart = $script:JsonIndex
        while ($script:JsonIndex -lt $script:JsonText.Length -and $script:JsonText[$script:JsonIndex] -ge '0' -and $script:JsonText[$script:JsonIndex] -le '9') { $script:JsonIndex++ }
        if ($script:JsonIndex -eq $exponentStart) { throw 'Invalid JSON number exponent.' }
    }
    if ($script:JsonIndex -eq $numberStart) { throw 'Invalid JSON value.' }
}

function Read-JsonObjectFile {
    param([string]$LiteralPath, [string]$Description)
    $attributes = [System.IO.File]::GetAttributes($LiteralPath)
    if (($attributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or
        ($attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "$Description must be a regular file without links."
    }
    $bytes = [System.IO.File]::ReadAllBytes($LiteralPath)
    $text = $script:StrictUtf8.GetString($bytes)
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }

    $script:JsonText = $text
    $script:JsonIndex = 0
    Read-StrictJsonValue
    Skip-JsonWhitespace
    if ($script:JsonIndex -ne $script:JsonText.Length) { throw "$Description contains trailing data after JSON." }

    $parsed = $script:JsonSerializer.DeserializeObject($text)
    if ($null -eq $parsed -or -not ($parsed -is [System.Collections.IDictionary])) {
        throw "$Description must contain a JSON object."
    }
    return ,$parsed
}

function Get-ExactDictionaryValue {
    param([System.Collections.IDictionary]$Dictionary, [string]$RequiredName, [string]$Description)
    $found = $false
    $actualKey = $null
    foreach ($candidateKey in $Dictionary.Keys) {
        if ($candidateKey -is [string] -and [string]::Equals([string]$candidateKey, $RequiredName, [System.StringComparison]::Ordinal)) {
            $found = $true
            $actualKey = $candidateKey
            break
        }
    }
    if (-not $found) { throw "$Description is missing required key '$RequiredName'." }
    return ,$Dictionary[$actualKey]
}

function Get-ScalarSortKey {
    param([string]$Value)
    $builder = New-Object System.Text.StringBuilder
    $position = 0
    while ($position -lt $Value.Length) {
        $unit = [int][char]$Value[$position]
        if ($unit -ge 0xD800 -and $unit -le 0xDBFF) {
            if ($position + 1 -ge $Value.Length) { throw 'A failed job name contains an unpaired surrogate.' }
            $lowUnit = [int][char]$Value[$position + 1]
            if ($lowUnit -lt 0xDC00 -or $lowUnit -gt 0xDFFF) { throw 'A failed job name contains an unpaired surrogate.' }
            $scalar = 0x10000 + (($unit - 0xD800) * 0x400) + ($lowUnit - 0xDC00)
            $position += 2
        } elseif ($unit -ge 0xDC00 -and $unit -le 0xDFFF) {
            throw 'A failed job name contains an unpaired surrogate.'
        } else {
            $scalar = $unit
            $position++
        }
        [void]$builder.Append($scalar.ToString('X6', [System.Globalization.CultureInfo]::InvariantCulture))
    }
    return $builder.ToString()
}

try {
    if ($args.Count -lt 1) { throw 'Usage: solution.ps1 ROOT' }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootArgument)) { throw 'ROOT must be a directory path.' }
    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    $rootAttributes = [System.IO.File]::GetAttributes($rootPath)
    if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0 -or
        ($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'ROOT must be a directory without links.'
    }

    $script:StrictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    Add-Type -AssemblyName System.Web.Extensions -ErrorAction Stop
    $script:JsonSerializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $script:JsonSerializer.MaxJsonLength = [int]::MaxValue
    $script:JsonSerializer.RecursionLimit = [int]::MaxValue

    $settingsPath = [System.IO.Path]::Combine($rootPath, 'settings.json')
    $settings = Read-JsonObjectFile -LiteralPath $settingsPath -Description 'settings.json'
    $enabledValue = Get-ExactDictionaryValue -Dictionary $settings -RequiredName 'enabled' -Description 'settings.json'
    if (-not ($enabledValue -is [bool])) { throw "settings.json key 'enabled' must be a boolean." }
    if (-not $enabledValue) { exit 0 }

    $jobsPath = [System.IO.Path]::Combine($rootPath, 'jobs')
    $jobsAttributes = [System.IO.File]::GetAttributes($jobsPath)
    if (($jobsAttributes -band [System.IO.FileAttributes]::Directory) -eq 0 -or
        ($jobsAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'jobs must be a directory without links.'
    }

    $failedNames = New-Object 'System.Collections.Generic.List[string]'
    $allJobPaths = [System.IO.Directory]::GetFiles($jobsPath)
    foreach ($jobPath in $allJobPaths) {
        $fileName = [System.IO.Path]::GetFileName($jobPath)
        if (-not $fileName.EndsWith('.json', [System.StringComparison]::Ordinal)) { continue }
        $jobAttributes = [System.IO.File]::GetAttributes($jobPath)
        if (($jobAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or
            ($jobAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }

        $job = Read-JsonObjectFile -LiteralPath $jobPath -Description "job file '$fileName'"
        $failedValue = Get-ExactDictionaryValue -Dictionary $job -RequiredName 'failed' -Description "job file '$fileName'"
        $nameValue = Get-ExactDictionaryValue -Dictionary $job -RequiredName 'name' -Description "job file '$fileName'"
        if (-not ($failedValue -is [bool])) { throw "job file '$fileName' key 'failed' must be a boolean." }
        if (-not ($nameValue -is [string]) -or $nameValue.Length -eq 0) { throw "job file '$fileName' key 'name' must be a nonempty string." }
        if ($failedValue) {
            $sortKey = Get-ScalarSortKey -Value $nameValue
            $null = $failedNames.Add($nameValue)
        }
    }

    # Encode each Unicode scalar as six hexadecimal digits; ordinal sorting of these keys
    # is exactly Unicode scalar-value ordering. Indexes retain duplicate names.
    $sortableKeys = New-Object 'System.Collections.Generic.List[string]'
    for ($nameIndex = 0; $nameIndex -lt $failedNames.Count; $nameIndex++) {
        $name = $failedNames[$nameIndex]
        $scalarKey = Get-ScalarSortKey -Value $name
        $null = $sortableKeys.Add($scalarKey + '!' + $nameIndex.ToString('D20', [System.Globalization.CultureInfo]::InvariantCulture))
    }
    $sortableKeys.Sort([System.StringComparer]::Ordinal)
    $orderedNames = New-Object 'System.Collections.Generic.List[string]'
    foreach ($sortableKey in $sortableKeys) {
        $separatorIndex = $sortableKey.LastIndexOf('!')
        $originalIndex = [int]::Parse($sortableKey.Substring($separatorIndex + 1), [System.Globalization.CultureInfo]::InvariantCulture)
        $null = $orderedNames.Add($failedNames[$originalIndex])
    }

    $outputPath = [System.IO.Path]::Combine($rootPath, 'failed.json')
    $outputExists = [System.IO.File]::Exists($outputPath) -or [System.IO.Directory]::Exists($outputPath)
    if ($outputExists) {
        $outputAttributes = [System.IO.File]::GetAttributes($outputPath)
        if (($outputAttributes -band [System.IO.FileAttributes]::Directory) -ne 0 -or
            ($outputAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'failed.json exists but is not a regular file without links.'
        }
    }

    [object[]]$outputArray = $orderedNames.ToArray()
    $outputJson = $script:JsonSerializer.Serialize($outputArray)
    $outputBytes = $script:StrictUtf8.GetBytes($outputJson)
    do {
        $outputToken = [guid]::NewGuid().ToString('N')
        $temporaryPath = [System.IO.Path]::Combine($rootPath, '.failed.json.' + $outputToken + '.tmp')
        $backupPath = [System.IO.Path]::Combine($rootPath, '.failed.json.' + $outputToken + '.bak')
    } while ([System.IO.File]::Exists($temporaryPath) -or [System.IO.Directory]::Exists($temporaryPath) -or
             [System.IO.File]::Exists($backupPath) -or [System.IO.Directory]::Exists($backupPath))
    $temporaryCreated = $false
    $backupCreated = $false
    try {
        $temporaryStream = New-Object System.IO.FileStream($temporaryPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $temporaryCreated = $true
        try {
            $temporaryStream.Write($outputBytes, 0, $outputBytes.Length)
        } finally {
            $temporaryStream.Dispose()
        }
        if ($outputExists) {
            [System.IO.File]::Replace($temporaryPath, $outputPath, $backupPath)
            $temporaryCreated = $false
            $backupCreated = $true
            [System.IO.File]::Delete($backupPath)
            $backupCreated = $false
        } else {
            [System.IO.File]::Move($temporaryPath, $outputPath)
            $temporaryCreated = $false
        }
    } finally {
        if ($temporaryCreated -and [System.IO.File]::Exists($temporaryPath)) {
            [System.IO.File]::Delete($temporaryPath)
        }
        if ($backupCreated -and [System.IO.File]::Exists($backupPath)) {
            [System.IO.File]::Delete($backupPath)
        }
    }
    exit 0
} catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
