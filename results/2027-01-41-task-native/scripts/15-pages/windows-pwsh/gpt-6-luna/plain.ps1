# Standalone Windows PowerShell 5.1 implementation.
$ErrorActionPreference = 'Stop'

function Get-ExactJsonProperty {
    param(
        [object] $JsonObject,
        [string] $PropertyName,
        [ref] $WasFound
    )

    $WasFound.Value = $false
    foreach ($jsonProperty in $JsonObject.PSObject.Properties) {
        if ([string]::Equals([string]$jsonProperty.Name, $PropertyName, [StringComparison]::Ordinal)) {
            $WasFound.Value = $true
            return ,$jsonProperty.Value
        }
    }
    return ,$null
}

try {
    if ($args.Count -lt 1) {
        throw 'ROOT is required.'
    }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) {
        throw 'ROOT must be a nonempty directory path.'
    }

    $rootPath = [IO.Path]::GetFullPath($rootArgument)
    $rootItem = Get-Item -LiteralPath $rootPath -Force
    if (-not ($rootItem -is [IO.DirectoryInfo])) {
        throw 'ROOT is not a directory.'
    }
    $pathItem = $rootItem
    while ($null -ne $pathItem) {
        if (($pathItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'Links are not allowed in ROOT paths.'
        }
        $pathItem = $pathItem.Parent
    }

    $feedPath = [IO.Path]::Combine($rootPath, 'feed.jsonl')
    $feedItem = Get-Item -LiteralPath $feedPath -Force
    if (($feedItem -isnot [IO.FileInfo]) -or (($feedItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'feed.jsonl must be a regular file without links.'
    }
    $feedBytes = [IO.File]::ReadAllBytes($feedPath)
    if ($feedBytes.Length -eq 0) {
        throw 'feed.jsonl is empty.'
    }

    $utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)
    $feedText = $utf8Strict.GetString($feedBytes)
    if ($feedText.Length -gt 0 -and $feedText[0] -eq [char]0xFEFF) {
        $feedText = $feedText.Substring(1)
    }

    # Split only at LF. Remove the CR that forms CRLF, and do not invent an
    # extra empty record for the single terminator at end-of-file.
    $lines = New-Object 'System.Collections.Generic.List[string]'
    $lineStart = 0
    for ($charIndex = 0; $charIndex -lt $feedText.Length; $charIndex++) {
        if ($feedText[$charIndex] -eq "`n") {
            $lineText = $feedText.Substring($lineStart, $charIndex - $lineStart)
            if ($lineText.Length -gt 0 -and $lineText[$lineText.Length - 1] -eq "`r") {
                $lineText = $lineText.Substring(0, $lineText.Length - 1)
            }
            [void]$lines.Add($lineText)
            $lineStart = $charIndex + 1
        }
    }
    if ($lineStart -lt $feedText.Length) {
        [void]$lines.Add($feedText.Substring($lineStart))
    }
    if ($lines.Count -eq 0) {
        throw 'feed.jsonl contains no records.'
    }

    $activeNames = New-Object 'System.Collections.Generic.List[string]'
    $seenNames = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $resultSeen = $false

    foreach ($lineText in $lines) {
        if ([string]::IsNullOrWhiteSpace($lineText)) {
            throw 'feed.jsonl contains an empty record.'
        }

        $record = ConvertFrom-Json -InputObject $lineText -ErrorAction Stop
        if ($null -eq $record -or $record -is [Array] -or $record -isnot [System.Management.Automation.PSCustomObject]) {
            throw 'Every record must be a JSON object.'
        }

        $kindFound = $false
        $kindValue = Get-ExactJsonProperty -JsonObject $record -PropertyName 'kind' -WasFound ([ref]$kindFound)
        if (-not $kindFound -or $kindValue -isnot [string] -or [string]::IsNullOrEmpty($kindValue)) {
            throw 'Every record must have a nonempty string kind.'
        }
        $kind = [string]$kindValue
        $payloadFound = $false
        $payloadValue = Get-ExactJsonProperty -JsonObject $record -PropertyName $kind -WasFound ([ref]$payloadFound)
        if (-not $payloadFound) {
            throw "Record kind '$kind' is missing its same-named payload."
        }
        if ($resultSeen) {
            throw 'Input contains records after the final result.'
        }

        switch -CaseSensitive ($kind) {
            'log' { continue }
            'progress' { continue }
            'error' { throw 'feed.jsonl contains an error record.' }
            'result' { $resultSeen = $true; continue }
            'data' {
                if ($null -eq $payloadValue -or $payloadValue -is [Array] -or $payloadValue -isnot [System.Management.Automation.PSCustomObject]) {
                    throw 'A data payload must be an object.'
                }
                $rowsFound = $false
                $rowsValue = Get-ExactJsonProperty -JsonObject $payloadValue -PropertyName 'rows' -WasFound ([ref]$rowsFound)
                if (-not $rowsFound -or $rowsValue -isnot [Array]) {
                    throw 'Every data payload must have a rows array.'
                }
                foreach ($rowObject in $rowsValue) {
                    if ($null -eq $rowObject -or $rowObject -is [Array] -or $rowObject -isnot [System.Management.Automation.PSCustomObject]) {
                        throw 'Every data row must be an object.'
                    }
                    $activeFound = $false
                    $activeValue = Get-ExactJsonProperty -JsonObject $rowObject -PropertyName 'active' -WasFound ([ref]$activeFound)
                    if (-not $activeFound -or $activeValue -isnot [bool]) {
                        throw 'Every data row must have a boolean active field.'
                    }
                    $nameFound = $false
                    $nameValue = Get-ExactJsonProperty -JsonObject $rowObject -PropertyName 'name' -WasFound ([ref]$nameFound)
                    if (-not $nameFound -or $nameValue -isnot [string] -or [string]::IsNullOrEmpty($nameValue)) {
                        throw 'Every data row must have a nonempty string name.'
                    }

                    # Ensure names consist of Unicode scalar values and construct
                    # a fixed-width scalar key for ordinal scalar-value sorting.
                    $name = [string]$nameValue
                    for ($nameIndex = 0; $nameIndex -lt $name.Length; $nameIndex++) {
                        $codeUnit = [int][char]$name[$nameIndex]
                        if ($codeUnit -ge 0xD800 -and $codeUnit -le 0xDBFF) {
                            if (($nameIndex + 1) -ge $name.Length) {
                                throw 'A name contains an unpaired surrogate.'
                            }
                            $lowUnit = [int][char]$name[$nameIndex + 1]
                            if ($lowUnit -lt 0xDC00 -or $lowUnit -gt 0xDFFF) {
                                throw 'A name contains an unpaired surrogate.'
                            }
                            $scalarValue = 0x10000 + (($codeUnit - 0xD800) * 0x400) + ($lowUnit - 0xDC00)
                            $nameIndex++
                        }
                        elseif ($codeUnit -ge 0xDC00 -and $codeUnit -le 0xDFFF) {
                            throw 'A name contains an unpaired surrogate.'
                        }
                        else {
                            $scalarValue = $codeUnit
                        }
                    }
                    if ([bool]$activeValue -and $seenNames.Add($name)) {
                        [void]$activeNames.Add($name)
                    }
                }
                continue
            }
            default { throw "Unknown record kind '$kind'." }
        }
    }

    if (-not $resultSeen) {
        throw 'feed.jsonl has no final result record.'
    }

    $nameArray = $activeNames.ToArray()
    $sortKeys = New-Object 'System.String[]' $nameArray.Length
    for ($nameIndex = 0; $nameIndex -lt $nameArray.Length; $nameIndex++) {
        $keyBuilder = New-Object System.Text.StringBuilder
        $currentName = $nameArray[$nameIndex]
        for ($charIndex = 0; $charIndex -lt $currentName.Length; $charIndex++) {
            $codeUnit = [int][char]$currentName[$charIndex]
            if ($codeUnit -ge 0xD800 -and $codeUnit -le 0xDBFF) {
                $lowUnit = [int][char]$currentName[$charIndex + 1]
                $scalarValue = 0x10000 + (($codeUnit - 0xD800) * 0x400) + ($lowUnit - 0xDC00)
                $charIndex++
            }
            else {
                $scalarValue = $codeUnit
            }
            [void]$keyBuilder.Append($scalarValue.ToString('X6', [Globalization.CultureInfo]::InvariantCulture))
        }
        $sortKeys[$nameIndex] = $keyBuilder.ToString()
    }
    [Array]::Sort([string[]]$sortKeys, [string[]]$nameArray, [StringComparer]::Ordinal)

    $targetPath = [IO.Path]::Combine($rootPath, 'names.json')
    $targetItem = Get-Item -LiteralPath $targetPath -Force -ErrorAction SilentlyContinue
    $targetExists = $null -ne $targetItem
    if ($targetExists) {
        if (($targetItem -isnot [IO.FileInfo]) -or (($targetItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) {
            throw 'names.json must be a regular file without links.'
        }
    }

    $jsonText = ConvertTo-Json -InputObject ([string[]]$nameArray) -Compress -Depth 3 -ErrorAction Stop
    $outputBytes = $utf8Strict.GetBytes(([string]$jsonText) + "`n")

    # No files are touched until all input and output data have been validated.
    $tempPath = [IO.Path]::Combine($rootPath, '.names.json.' + [Guid]::NewGuid().ToString('N') + '.tmp')
    $backupPath = [IO.Path]::Combine($rootPath, '.names.json.' + [Guid]::NewGuid().ToString('N') + '.bak')
    $stream = $null
    try {
        $stream = New-Object System.IO.FileStream($tempPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $stream.Write($outputBytes, 0, $outputBytes.Length)
        $stream.Flush($true)
        $stream.Dispose()
        $stream = $null
        if ($targetExists) {
            [IO.File]::Replace($tempPath, $targetPath, $backupPath)
            $tempPath = $null
            [IO.File]::Delete($backupPath)
            $backupPath = $null
        }
        else {
            [IO.File]::Move($tempPath, $targetPath)
            $tempPath = $null
        }
    }
    finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
        if ($null -ne $tempPath -and [IO.File]::Exists($tempPath)) {
            [IO.File]::Delete($tempPath)
        }
        if ($null -ne $backupPath -and [IO.File]::Exists($backupPath)) {
            [IO.File]::Delete($backupPath)
        }
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
