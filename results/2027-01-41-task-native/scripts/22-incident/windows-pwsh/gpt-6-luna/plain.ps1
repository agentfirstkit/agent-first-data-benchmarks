$ErrorActionPreference = 'Stop'

function New-JsonNode {
    param([string]$Kind, [object]$Value, [int]$Start, [int]$End)
    return [pscustomobject]@{ Kind = $Kind; Value = $Value; Start = $Start; End = $End }
}

function Skip-JsonWhitespace {
    while ($script:JsonPos -lt $script:JsonLength) {
        $char = $script:JsonText[$script:JsonPos]
        if ($char -eq [char]0x20 -or $char -eq [char]0x09 -or $char -eq [char]0x0A -or $char -eq [char]0x0D) {
            $script:JsonPos++
        } else {
            break
        }
    }
}

function Read-JsonString {
    if ($script:JsonPos -ge $script:JsonLength -or $script:JsonText[$script:JsonPos] -ne [char]'"') {
        throw 'Expected a JSON string.'
    }
    $script:JsonPos++
    $builder = New-Object System.Text.StringBuilder
    while ($script:JsonPos -lt $script:JsonLength) {
        $char = $script:JsonText[$script:JsonPos]
        $script:JsonPos++
        if ($char -eq [char]'"') { return $builder.ToString() }
        if ([int]$char -lt 0x20) { throw 'Unescaped control character in JSON string.' }
        if ($char -ne [char]'\') {
            [void]$builder.Append($char)
            continue
        }
        if ($script:JsonPos -ge $script:JsonLength) { throw 'Incomplete JSON escape.' }
        $escape = $script:JsonText[$script:JsonPos]
        $script:JsonPos++
        switch ([int]$escape) {
            0x22 { [void]$builder.Append([char]0x22) }
            0x5C { [void]$builder.Append([char]0x5C) }
            0x2F { [void]$builder.Append([char]0x2F) }
            0x62  { [void]$builder.Append([char]0x08) }
            0x66  { [void]$builder.Append([char]0x0C) }
            0x6E  { [void]$builder.Append([char]0x0A) }
            0x72  { [void]$builder.Append([char]0x0D) }
            0x74  { [void]$builder.Append([char]0x09) }
            0x75 {
                if ($script:JsonPos + 4 -gt $script:JsonLength) { throw 'Incomplete Unicode escape.' }
                $hex = $script:JsonText.Substring($script:JsonPos, 4)
                if ($hex -notmatch '\A[0-9A-Fa-f]{4}\z') { throw 'Invalid Unicode escape.' }
                [void]$builder.Append([char][Convert]::ToInt32($hex, 16))
                $script:JsonPos += 4
            }
            default { throw 'Invalid JSON escape.' }
        }
    }
    throw 'Unterminated JSON string.'
}

function Read-JsonValue {
    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonLength) { throw 'Expected a JSON value.' }
    $start = $script:JsonPos
    $char = $script:JsonText[$script:JsonPos]

    if ($char -eq [char]'"') {
        $stringValue = Read-JsonString
        return ,(New-JsonNode 'string' $stringValue $start $script:JsonPos)
    }

    if ($char -eq [char]'{') {
        $script:JsonPos++
        $members = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
        Skip-JsonWhitespace
        if ($script:JsonPos -lt $script:JsonLength -and $script:JsonText[$script:JsonPos] -eq [char]'}') {
            $script:JsonPos++
            return ,(New-JsonNode 'object' $members $start $script:JsonPos)
        }
        while ($true) {
            Skip-JsonWhitespace
            $key = Read-JsonString
            if ($members.ContainsKey($key)) { throw 'Duplicate JSON object key.' }
            Skip-JsonWhitespace
            if ($script:JsonPos -ge $script:JsonLength -or $script:JsonText[$script:JsonPos] -ne [char]':') { throw 'Expected colon after JSON object key.' }
            $script:JsonPos++
            $memberValue = Read-JsonValue
            $members.Add($key, $memberValue)
            Skip-JsonWhitespace
            if ($script:JsonPos -ge $script:JsonLength) { throw 'Unterminated JSON object.' }
            if ($script:JsonText[$script:JsonPos] -eq [char]'}') {
                $script:JsonPos++
                break
            }
            if ($script:JsonText[$script:JsonPos] -ne [char]',') { throw 'Expected comma in JSON object.' }
            $script:JsonPos++
        }
        return ,(New-JsonNode 'object' $members $start $script:JsonPos)
    }

    if ($char -eq [char]'[') {
        $script:JsonPos++
        $items = New-Object System.Collections.ArrayList
        Skip-JsonWhitespace
        if ($script:JsonPos -lt $script:JsonLength -and $script:JsonText[$script:JsonPos] -eq [char]']') {
            $script:JsonPos++
            return ,(New-JsonNode 'array' $items $start $script:JsonPos)
        }
        while ($true) {
            $item = Read-JsonValue
            [void]$items.Add($item)
            Skip-JsonWhitespace
            if ($script:JsonPos -ge $script:JsonLength) { throw 'Unterminated JSON array.' }
            if ($script:JsonText[$script:JsonPos] -eq [char]']') {
                $script:JsonPos++
                break
            }
            if ($script:JsonText[$script:JsonPos] -ne [char]',') { throw 'Expected comma in JSON array.' }
            $script:JsonPos++
        }
        return ,(New-JsonNode 'array' $items $start $script:JsonPos)
    }

    if ($char -eq [char]'t' -and $script:JsonPos + 4 -le $script:JsonLength -and $script:JsonText.Substring($script:JsonPos, 4) -ceq 'true') {
        $script:JsonPos += 4
        return ,(New-JsonNode 'boolean' $true $start $script:JsonPos)
    }
    if ($char -eq [char]'f' -and $script:JsonPos + 5 -le $script:JsonLength -and $script:JsonText.Substring($script:JsonPos, 5) -ceq 'false') {
        $script:JsonPos += 5
        return ,(New-JsonNode 'boolean' $false $start $script:JsonPos)
    }
    if ($char -eq [char]'n' -and $script:JsonPos + 4 -le $script:JsonLength -and $script:JsonText.Substring($script:JsonPos, 4) -ceq 'null') {
        $script:JsonPos += 4
        return ,(New-JsonNode 'null' $null $start $script:JsonPos)
    }

    while ($script:JsonPos -lt $script:JsonLength) {
        $numberChar = $script:JsonText[$script:JsonPos]
        if ($numberChar -eq [char]',' -or $numberChar -eq [char]']' -or $numberChar -eq [char]'}' -or
            $numberChar -eq [char]0x20 -or $numberChar -eq [char]0x09 -or $numberChar -eq [char]0x0A -or $numberChar -eq [char]0x0D) { break }
        $script:JsonPos++
    }
    if ($script:JsonPos -eq $start) { throw 'Invalid JSON value.' }
    $number = $script:JsonText.Substring($start, $script:JsonPos - $start)
    if ($number -cnotmatch '\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\z') { throw 'Invalid JSON number.' }
    return ,(New-JsonNode 'number' $number $start $script:JsonPos)
}

function Read-JsonDocument {
    param([string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $utf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $text = $utf8.GetString($bytes)
    $script:JsonText = $text
    $script:JsonLength = $text.Length
    $script:JsonPos = 0
    if ($script:JsonLength -gt 0 -and $script:JsonText[0] -eq [char]0xFEFF) { $script:JsonPos = 1 }
    $document = Read-JsonValue
    Skip-JsonWhitespace
    if ($script:JsonPos -ne $script:JsonLength) { throw "Trailing content in JSON file: $Path" }
    if ($document.Kind -ne 'object') { throw "JSON root must be an object: $Path" }
    return ,([pscustomobject]@{ Bytes = $bytes; Text = $text; Root = $document })
}

function Get-RequiredMember {
    param([object]$ObjectNode, [string]$Name, [string]$FileName)
    if (-not $ObjectNode.Value.ContainsKey($Name)) { throw "Missing '$Name' in $FileName." }
    return ,$ObjectNode.Value[$Name]
}

function Require-Boolean {
    param([object]$Node, [string]$Name, [string]$FileName)
    if ($Node.Kind -ne 'boolean') { throw "'$Name' must be a boolean in $FileName." }
    return [bool]$Node.Value
}

try {
    if ($args.Count -ne 1) { throw 'Supply exactly one ROOT positional argument.' }
    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) { throw 'ROOT is not an existing directory.' }

    $ticketPath = [System.IO.Path]::Combine($rootPath, 'ticket.json')
    $ticketDoc = Read-JsonDocument $ticketPath
    $phaseNode = Get-RequiredMember $ticketDoc.Root 'phase' 'ticket.json'
    if ($phaseNode.Kind -ne 'string') { throw "'phase' must be a string in ticket.json." }
    $phase = [string]$phaseNode.Value
    if ($phase -ceq 'closed') { exit 0 }
    if ($phase -cne 'open' -and $phase -cne 'paged') { throw "Unsupported ticket phase '$phase'." }

    $signalsPath = [System.IO.Path]::Combine($rootPath, 'signals.json')
    $signalsDoc = Read-JsonDocument $signalsPath
    $criticalNode = Get-RequiredMember $signalsDoc.Root 'critical' 'signals.json'
    $mutedNode = Get-RequiredMember $signalsDoc.Root 'muted' 'signals.json'
    $critical = Require-Boolean $criticalNode 'critical' 'signals.json'
    $muted = Require-Boolean $mutedNode 'muted' 'signals.json'

    if ($muted) {
        $target = 'open'
    } elseif ($critical) {
        $target = 'paged'
    } else {
        $eastPath = [System.IO.Path]::Combine($rootPath, 'east.json')
        $westPath = [System.IO.Path]::Combine($rootPath, 'west.json')
        $eastDoc = Read-JsonDocument $eastPath
        $westDoc = Read-JsonDocument $westPath
        $eastDownNode = Get-RequiredMember $eastDoc.Root 'down' 'east.json'
        $westDownNode = Get-RequiredMember $westDoc.Root 'down' 'west.json'
        $eastDown = Require-Boolean $eastDownNode 'down' 'east.json'
        $westDown = Require-Boolean $westDownNode 'down' 'west.json'
        if ($eastDown -and $westDown) { $target = 'paged' } else { $target = 'open' }
    }

    if ($phase -ceq 'paged' -and $target -ceq 'open') {
        $ackNode = Get-RequiredMember $ticketDoc.Root 'acknowledged' 'ticket.json'
        $acknowledged = Require-Boolean $ackNode 'acknowledged' 'ticket.json'
        if (-not $acknowledged) { throw 'ticket.json must have acknowledged=true before changing paged to open.' }
    }

    if ($phase -cne $target) {
        $utf8 = [System.Text.UTF8Encoding]::new($false, $true)
        $byteStart = $utf8.GetByteCount($ticketDoc.Text.Substring(0, $phaseNode.Start))
        $byteEnd = $utf8.GetByteCount($ticketDoc.Text.Substring(0, $phaseNode.End))
        $replacement = $utf8.GetBytes('"' + $target + '"')
        $result = New-Object byte[] ($byteStart + $replacement.Length + $ticketDoc.Bytes.Length - $byteEnd)
        [System.Array]::Copy($ticketDoc.Bytes, 0, $result, 0, $byteStart)
        [System.Array]::Copy($replacement, 0, $result, $byteStart, $replacement.Length)
        [System.Array]::Copy($ticketDoc.Bytes, $byteEnd, $result, $byteStart + $replacement.Length, $ticketDoc.Bytes.Length - $byteEnd)
        [System.IO.File]::WriteAllBytes($ticketPath, $result)
    }
    exit 0
} catch {
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
