#requires -version 5.1
$ErrorActionPreference = 'Stop'

function Get-FirstJsonCharacter {
    param([string]$Text)
    for ($position = 0; $position -lt $Text.Length; $position++) {
        $character = $Text[$position]
        if (($character -ne [char]0x20) -and ($character -ne [char]0x09) -and ($character -ne [char]0x0D) -and ($character -ne [char]0x0A)) {
            return $character
        }
    }
    throw 'Empty JSON document.'
}

function Assert-AsciiObjectKeys {
    param([object]$Value)
    if ($Value -is [System.Collections.IDictionary]) {
        foreach ($entry in $Value.GetEnumerator()) {
            $keyText = [string]$entry.Key
            for ($keyPosition = 0; $keyPosition -lt $keyText.Length; $keyPosition++) {
                if ([int][char]$keyText[$keyPosition] -gt 127) { throw 'JSON object key is not ASCII.' }
            }
            Assert-AsciiObjectKeys -Value $entry.Value
        }
    } elseif (($Value -is [System.Array]) -or ($Value -is [System.Collections.IList])) {
        foreach ($element in $Value) { Assert-AsciiObjectKeys -Value $element }
    }
}

function Get-ExactDictionaryValue {
    param([System.Collections.IDictionary]$Dictionary, [string]$KeyName)
    foreach ($entry in $Dictionary.GetEnumerator()) {
        if ([string]::Equals([string]$entry.Key, $KeyName, [System.StringComparison]::Ordinal)) {
            return ,$entry.Value
        }
    }
    throw ("Required JSON key missing: {0}" -f $KeyName)
}

function Assert-ScalarString {
    param([string]$Text)
    if ($null -eq $Text -or $Text.Length -eq 0) { throw 'Name must be a nonempty string.' }
    for ($textPosition = 0; $textPosition -lt $Text.Length; $textPosition++) {
        $codeUnit = [int][char]$Text[$textPosition]
        if (($codeUnit -ge 0xD800) -and ($codeUnit -le 0xDBFF)) {
            if (($textPosition + 1) -ge $Text.Length) { throw 'Name contains an invalid Unicode scalar sequence.' }
            $nextUnit = [int][char]$Text[$textPosition + 1]
            if (($nextUnit -lt 0xDC00) -or ($nextUnit -gt 0xDFFF)) { throw 'Name contains an invalid Unicode scalar sequence.' }
            $textPosition++
        } elseif (($codeUnit -ge 0xDC00) -and ($codeUnit -le 0xDFFF)) {
            throw 'Name contains an invalid Unicode scalar sequence.'
        }
    }
}

function Compare-ScalarStrings {
    param([string]$LeftText, [string]$RightText)
    $leftPosition = 0
    $rightPosition = 0
    while (($leftPosition -lt $LeftText.Length) -and ($rightPosition -lt $RightText.Length)) {
        $leftUnit = [int][char]$LeftText[$leftPosition]
        if (($leftUnit -ge 0xD800) -and ($leftUnit -le 0xDBFF)) {
            $leftScalar = 0x10000 + (($leftUnit - 0xD800) * 0x400) + ([int][char]$LeftText[$leftPosition + 1] - 0xDC00)
            $leftPosition += 2
        } else {
            $leftScalar = $leftUnit
            $leftPosition++
        }
        $rightUnit = [int][char]$RightText[$rightPosition]
        if (($rightUnit -ge 0xD800) -and ($rightUnit -le 0xDBFF)) {
            $rightScalar = 0x10000 + (($rightUnit - 0xD800) * 0x400) + ([int][char]$RightText[$rightPosition + 1] - 0xDC00)
            $rightPosition += 2
        } else {
            $rightScalar = $rightUnit
            $rightPosition++
        }
        if ($leftScalar -lt $rightScalar) { return -1 }
        if ($leftScalar -gt $rightScalar) { return 1 }
    }
    if ($leftPosition -lt $LeftText.Length) { return 1 }
    if ($rightPosition -lt $RightText.Length) { return -1 }
    return 0
}

function ConvertTo-JsonStringLiteral {
    param([string]$Text)
    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append([char]0x22)
    for ($literalPosition = 0; $literalPosition -lt $Text.Length; $literalPosition++) {
        $literalCharacter = $Text[$literalPosition]
        $literalCode = [int][char]$literalCharacter
        if ($literalCharacter -eq [char]0x22) {
            [void]$builder.Append('\"')
        } elseif ($literalCharacter -eq [char]0x5C) {
            [void]$builder.Append('\\')
        } elseif ($literalCode -lt 0x20) {
            [void]$builder.Append('\u')
            [void]$builder.Append($literalCode.ToString('x4', [Globalization.CultureInfo]::InvariantCulture))
        } else {
            [void]$builder.Append($literalCharacter)
        }
    }
    [void]$builder.Append([char]0x22)
    return $builder.ToString()
}

function Get-FileTextStrictUtf8 {
    param([string]$FilePath)
    $fileBytes = [System.IO.File]::ReadAllBytes($FilePath)
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    return $strictUtf8.GetString($fileBytes)
}

function Assert-RegularPath {
    param([string]$PathText, [bool]$MustExist, [bool]$DirectoryExpected)
    if (-not [System.IO.File]::Exists($PathText) -and -not [System.IO.Directory]::Exists($PathText)) {
        if ($MustExist) { throw ("Required path does not exist: {0}" -f $PathText) }
        return $false
    }
    $attributes = [System.IO.File]::GetAttributes($PathText)
    if (($attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Links and reparse points are not allowed.' }
    $isDirectory = (($attributes -band [System.IO.FileAttributes]::Directory) -ne 0)
    if ($isDirectory -ne $DirectoryExpected) { throw 'Path has the wrong file type.' }
    return $true
}

$temporaryPath = $null
try {
    if ($args.Count -lt 1) { throw 'ROOT positional argument is required.' }
    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) { throw 'ROOT must be a directory path.' }
    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    [void](Assert-RegularPath -PathText $rootPath -MustExist $true -DirectoryExpected $true)

    $gatePath = [System.IO.Path]::Combine($rootPath, 'gate.jsonl')
    $groupsPath = [System.IO.Path]::Combine($rootPath, 'groups.json')
    $routePath = [System.IO.Path]::Combine($rootPath, 'route.json')
    [void](Assert-RegularPath -PathText $gatePath -MustExist $true -DirectoryExpected $false)
    [void](Assert-RegularPath -PathText $groupsPath -MustExist $true -DirectoryExpected $false)
    $routeExists = Assert-RegularPath -PathText $routePath -MustExist $false -DirectoryExpected $false

    Add-Type -AssemblyName System.Web.Extensions
    $jsonSerializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $jsonSerializer.MaxJsonLength = [int]::MaxValue
    $jsonSerializer.RecursionLimit = 1000

    # Validate the result-only protocol-v1 JSON Lines invocation first.
    $gateText = Get-FileTextStrictUtf8 -FilePath $gatePath
    $resultSeen = $false
    $recordCount = 0
    $lineStart = 0
    for ($linePosition = 0; $linePosition -lt $gateText.Length; $linePosition++) {
        if ($gateText[$linePosition] -eq [char]0x0A) {
            $lineLength = $linePosition - $lineStart
            if (($lineLength -gt 0) -and ($gateText[$lineStart + $lineLength - 1] -eq [char]0x0D)) { $lineLength-- }
            if ($resultSeen) { throw 'A record follows the final result record.' }
            if ($lineLength -le 0) { throw 'Blank JSON Lines record.' }
            $lineText = $gateText.Substring($lineStart, $lineLength)
            if ((Get-FirstJsonCharacter -Text $lineText) -ne [char]0x7B) { throw 'Each gate record must be a JSON object.' }
            $gateRecord = $jsonSerializer.DeserializeObject($lineText)
            if ($gateRecord -isnot [System.Collections.IDictionary]) { throw 'Each gate record must be a JSON object.' }
            Assert-AsciiObjectKeys -Value $gateRecord
            $recordKind = Get-ExactDictionaryValue -Dictionary $gateRecord -KeyName 'kind'
            if ($recordKind -isnot [string]) { throw 'Gate record kind must be a string.' }
            if ([string]::Equals($recordKind, 'log', [System.StringComparison]::Ordinal)) {
                $unusedPayload = Get-ExactDictionaryValue -Dictionary $gateRecord -KeyName 'log'
            } elseif ([string]::Equals($recordKind, 'progress', [System.StringComparison]::Ordinal)) {
                $unusedPayload = Get-ExactDictionaryValue -Dictionary $gateRecord -KeyName 'progress'
            } elseif ([string]::Equals($recordKind, 'result', [System.StringComparison]::Ordinal)) {
                $resultPayload = Get-ExactDictionaryValue -Dictionary $gateRecord -KeyName 'result'
                if ($resultPayload -isnot [System.Collections.IDictionary]) { throw 'Result payload must be an object.' }
                $readyValue = Get-ExactDictionaryValue -Dictionary $resultPayload -KeyName 'ready'
                if (($readyValue -isnot [bool]) -or (-not $readyValue)) { throw 'Result ready must be boolean true.' }
                $resultSeen = $true
            } else {
                throw 'Unsupported gate record kind.'
            }
            $recordCount++
            $lineStart = $linePosition + 1
        }
    }
    if ($lineStart -lt $gateText.Length) {
        if ($resultSeen) { throw 'A record follows the final result record.' }
        $lineText = $gateText.Substring($lineStart)
        if ((Get-FirstJsonCharacter -Text $lineText) -ne [char]0x7B) { throw 'Each gate record must be a JSON object.' }
        $gateRecord = $jsonSerializer.DeserializeObject($lineText)
        if ($gateRecord -isnot [System.Collections.IDictionary]) { throw 'Each gate record must be a JSON object.' }
        Assert-AsciiObjectKeys -Value $gateRecord
        $recordKind = Get-ExactDictionaryValue -Dictionary $gateRecord -KeyName 'kind'
        if ($recordKind -isnot [string]) { throw 'Gate record kind must be a string.' }
        if ([string]::Equals($recordKind, 'log', [System.StringComparison]::Ordinal)) {
            $unusedPayload = Get-ExactDictionaryValue -Dictionary $gateRecord -KeyName 'log'
        } elseif ([string]::Equals($recordKind, 'progress', [System.StringComparison]::Ordinal)) {
            $unusedPayload = Get-ExactDictionaryValue -Dictionary $gateRecord -KeyName 'progress'
        } elseif ([string]::Equals($recordKind, 'result', [System.StringComparison]::Ordinal)) {
            $resultPayload = Get-ExactDictionaryValue -Dictionary $gateRecord -KeyName 'result'
            if ($resultPayload -isnot [System.Collections.IDictionary]) { throw 'Result payload must be an object.' }
            $readyValue = Get-ExactDictionaryValue -Dictionary $resultPayload -KeyName 'ready'
            if (($readyValue -isnot [bool]) -or (-not $readyValue)) { throw 'Result ready must be boolean true.' }
            $resultSeen = $true
        } else {
            throw 'Unsupported gate record kind.'
        }
        $recordCount++
    }
    if (($recordCount -eq 0) -or (-not $resultSeen)) { throw 'Gate file must end with one ready result record.' }

    # Parse groups.json as raw JSON, preserving JSON string values exactly.
    $groupsText = Get-FileTextStrictUtf8 -FilePath $groupsPath
    if ((Get-FirstJsonCharacter -Text $groupsText) -ne [char]0x5B) { throw 'groups.json root must be an array.' }
    $groupsValue = $jsonSerializer.DeserializeObject($groupsText)
    if ($groupsValue -isnot [System.Array]) { throw 'groups.json root must be an array.' }
    Assert-AsciiObjectKeys -Value $groupsValue

    $nameSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $qualifiedNames = New-Object 'System.Collections.Generic.List[string]'
    foreach ($groupValue in $groupsValue) {
        if ($groupValue -isnot [System.Collections.IDictionary]) { throw 'Each group must be an object.' }
        $membersValue = Get-ExactDictionaryValue -Dictionary $groupValue -KeyName 'members'
        if ($membersValue -isnot [System.Array]) { throw 'Each group members value must be an array.' }
        foreach ($memberValue in $membersValue) {
            if ($memberValue -isnot [System.Collections.IDictionary]) { throw 'Each member must be an object.' }
            $enabledValue = Get-ExactDictionaryValue -Dictionary $memberValue -KeyName 'enabled'
            if ($enabledValue -isnot [bool]) { throw 'Member enabled must be boolean.' }
            if ($enabledValue) {
                $primaryValue = Get-ExactDictionaryValue -Dictionary $memberValue -KeyName 'primary'
                if ($primaryValue -isnot [bool]) { throw 'Enabled member primary must be boolean.' }
                $nameValue = Get-ExactDictionaryValue -Dictionary $memberValue -KeyName 'name'
                if ($nameValue -isnot [string]) { throw 'Enabled member name must be a nonempty string.' }
                Assert-ScalarString -Text $nameValue
                if ($primaryValue) {
                    $wasAdded = $nameSet.Add($nameValue)
                    if ($wasAdded) { $qualifiedNames.Add($nameValue) }
                }
            }
        }
    }
    if ($qualifiedNames.Count -ne 2) { throw 'Exactly two distinct enabled primary names are required.' }
    if ((Compare-ScalarStrings -LeftText $qualifiedNames[0] -RightText $qualifiedNames[1]) -gt 0) {
        $swapName = $qualifiedNames[0]
        $qualifiedNames[0] = $qualifiedNames[1]
        $qualifiedNames[1] = $swapName
    }
    $routeJson = '[' + (ConvertTo-JsonStringLiteral -Text $qualifiedNames[0]) + ',' + (ConvertTo-JsonStringLiteral -Text $qualifiedNames[1]) + ']'
    $routeBytes = (New-Object System.Text.UTF8Encoding($false, $true)).GetBytes($routeJson)

    # All inputs are validated. Stage beside route.json and atomically publish it.
    for ($attemptNumber = 0; $attemptNumber -lt 20; $attemptNumber++) {
        $temporaryPath = [System.IO.Path]::Combine($rootPath, ('route.json.' + [Guid]::NewGuid().ToString('N') + '.tmp'))
        try {
            $outputStream = New-Object System.IO.FileStream($temporaryPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
            break
        } catch [System.IO.IOException] {
            $temporaryPath = $null
            if ($attemptNumber -eq 19) { throw }
        }
    }
    if ($null -eq $outputStream) { throw 'Unable to create output staging file.' }
    try {
        $outputStream.Write($routeBytes, 0, $routeBytes.Length)
        $outputStream.Flush($true)
    } finally {
        $outputStream.Dispose()
    }
    if ($routeExists) {
        $backupPath = [System.IO.Path]::Combine($rootPath, ('route.json.' + [Guid]::NewGuid().ToString('N') + '.bak'))
        [System.IO.File]::Replace($temporaryPath, $routePath, $backupPath, $true)
        $temporaryPath = $null
        try {
            [System.IO.File]::Delete($backupPath)
            $backupPath = $null
        } catch {
            $temporaryPath = [System.IO.Path]::Combine($rootPath, ('route.json.' + [Guid]::NewGuid().ToString('N') + '.rollback'))
            [System.IO.File]::Replace($backupPath, $routePath, $temporaryPath, $true)
            $backupPath = $null
            throw
        }
    } else {
        [System.IO.File]::Move($temporaryPath, $routePath)
        $temporaryPath = $null
    }
    exit 0
} catch {
    if ($null -ne $temporaryPath) {
        try {
            if ([System.IO.File]::Exists($temporaryPath)) { [System.IO.File]::Delete($temporaryPath) }
        } catch { }
    }
    [Console]::Error.WriteLine('solution.ps1: validation or publication failed.')
    exit 1
}
