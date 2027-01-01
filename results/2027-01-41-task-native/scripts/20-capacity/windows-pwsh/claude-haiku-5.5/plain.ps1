Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---------- strict JSON reader that records character positions ----------

$script:JsonText = ''
$script:JsonLen = 0
$script:JsonPos = 0

function Get-JsonChar([int]$index) {
    if ($index -ge 0 -and $index -lt $script:JsonLen) { return [string]$script:JsonText[$index] }
    return ''
}

function Test-JsonDigit([string]$ch) {
    if ($ch.Length -ne 1) { return $false }
    $code = [int][char]$ch
    return ($code -ge 48 -and $code -le 57)
}

function New-JsonNode([string]$kind, [int]$start, [int]$end) {
    return [pscustomobject]@{
        Kind    = $kind
        Start   = $start
        End     = $end
        Text    = ''
        IsInt   = $false
        Members = $null
    }
}

function Skip-JsonWhitespace {
    while ($script:JsonPos -lt $script:JsonLen) {
        $ch = Get-JsonChar $script:JsonPos
        if ($ch -ceq ' ' -or $ch -ceq "`t" -or $ch -ceq "`n" -or $ch -ceq "`r") {
            $script:JsonPos++
        }
        else { break }
    }
}

function Read-JsonString {
    if ((Get-JsonChar $script:JsonPos) -cne '"') { throw 'expected string' }
    $script:JsonPos++
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($script:JsonPos -ge $script:JsonLen) { throw 'unterminated string' }
        $ch = Get-JsonChar $script:JsonPos
        if ($ch -ceq '"') {
            $script:JsonPos++
            return $sb.ToString()
        }
        if ([int][char]$ch -lt 32) { throw 'control character in string' }
        if ($ch -ceq '\') {
            $esc = Get-JsonChar ($script:JsonPos + 1)
            if ($esc -ceq 'u') {
                if ($script:JsonPos + 6 -gt $script:JsonLen) { throw 'short unicode escape' }
                $hex = $script:JsonText.Substring($script:JsonPos + 2, 4)
                if ($hex -cnotmatch '^[0-9A-Fa-f]{4}$') { throw 'bad unicode escape' }
                [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                $script:JsonPos += 6
            }
            else {
                if ($esc -ceq '"') { $out = '"' }
                elseif ($esc -ceq '\') { $out = '\' }
                elseif ($esc -ceq '/') { $out = '/' }
                elseif ($esc -ceq 'b') { $out = [string][char]8 }
                elseif ($esc -ceq 'f') { $out = [string][char]12 }
                elseif ($esc -ceq 'n') { $out = [string][char]10 }
                elseif ($esc -ceq 'r') { $out = [string][char]13 }
                elseif ($esc -ceq 't') { $out = [string][char]9 }
                else { throw 'bad escape' }
                [void]$sb.Append($out)
                $script:JsonPos += 2
            }
        }
        else {
            [void]$sb.Append($ch)
            $script:JsonPos++
        }
    }
}

function Read-JsonNumber {
    $start = $script:JsonPos
    $p = $script:JsonPos
    if ((Get-JsonChar $p) -ceq '-') { $p++ }
    $first = Get-JsonChar $p
    if ($first -ceq '0') {
        $p++
    }
    elseif (Test-JsonDigit $first) {
        while (Test-JsonDigit (Get-JsonChar $p)) { $p++ }
    }
    else { throw 'bad number' }
    $isInt = $true
    if ((Get-JsonChar $p) -ceq '.') {
        $isInt = $false
        $p++
        if (-not (Test-JsonDigit (Get-JsonChar $p))) { throw 'bad fraction' }
        while (Test-JsonDigit (Get-JsonChar $p)) { $p++ }
    }
    $expCh = Get-JsonChar $p
    if ($expCh -ceq 'e' -or $expCh -ceq 'E') {
        $isInt = $false
        $p++
        $sign = Get-JsonChar $p
        if ($sign -ceq '+' -or $sign -ceq '-') { $p++ }
        if (-not (Test-JsonDigit (Get-JsonChar $p))) { throw 'bad exponent' }
        while (Test-JsonDigit (Get-JsonChar $p)) { $p++ }
    }
    $script:JsonPos = $p
    $node = New-JsonNode 'number' $start $p
    $node.Text = $script:JsonText.Substring($start, $p - $start)
    $node.IsInt = $isInt
    return $node
}

function Read-JsonObject {
    $start = $script:JsonPos
    $script:JsonPos++
    $members = New-Object System.Collections.Generic.List[object]
    Skip-JsonWhitespace
    if ((Get-JsonChar $script:JsonPos) -ceq '}') {
        $script:JsonPos++
    }
    else {
        while ($true) {
            Skip-JsonWhitespace
            $key = Read-JsonString
            foreach ($existing in $members) {
                if ($existing.Key -ceq $key) { throw 'duplicate key' }
            }
            Skip-JsonWhitespace
            if ((Get-JsonChar $script:JsonPos) -cne ':') { throw 'expected colon' }
            $script:JsonPos++
            $value = Read-JsonValue
            $members.Add([pscustomobject]@{ Key = $key; Value = $value })
            Skip-JsonWhitespace
            $sep = Get-JsonChar $script:JsonPos
            if ($sep -ceq ',') { $script:JsonPos++; continue }
            if ($sep -ceq '}') { $script:JsonPos++; break }
            throw 'expected comma or closing brace'
        }
    }
    $node = New-JsonNode 'object' $start $script:JsonPos
    $node.Members = $members
    return $node
}

function Read-JsonArray {
    $start = $script:JsonPos
    $script:JsonPos++
    $items = New-Object System.Collections.Generic.List[object]
    Skip-JsonWhitespace
    if ((Get-JsonChar $script:JsonPos) -ceq ']') {
        $script:JsonPos++
    }
    else {
        while ($true) {
            [void]$items.Add((Read-JsonValue))
            Skip-JsonWhitespace
            $sep = Get-JsonChar $script:JsonPos
            if ($sep -ceq ',') { $script:JsonPos++; continue }
            if ($sep -ceq ']') { $script:JsonPos++; break }
            throw 'expected comma or closing bracket'
        }
    }
    return (New-JsonNode 'array' $start $script:JsonPos)
}

function Read-JsonValue {
    Skip-JsonWhitespace
    if ($script:JsonPos -ge $script:JsonLen) { throw 'unexpected end of input' }
    $start = $script:JsonPos
    $ch = Get-JsonChar $start
    if ($ch -ceq '{') { return (Read-JsonObject) }
    if ($ch -ceq '[') { return (Read-JsonArray) }
    if ($ch -ceq '"') {
        $str = Read-JsonString
        $node = New-JsonNode 'string' $start $script:JsonPos
        $node.Text = $str
        return $node
    }
    if ($ch -ceq '-' -or (Test-JsonDigit $ch)) { return (Read-JsonNumber) }
    foreach ($lit in @('true', 'false', 'null')) {
        $litEnd = $start + $lit.Length
        if ($litEnd -le $script:JsonLen -and $script:JsonText.Substring($start, $lit.Length) -ceq $lit) {
            $script:JsonPos = $litEnd
            $node = New-JsonNode 'literal' $start $litEnd
            $node.Text = $lit
            return $node
        }
    }
    throw 'unexpected character'
}

function Read-JsonDocument([string]$text) {
    $script:JsonText = $text
    $script:JsonLen = $text.Length
    $script:JsonPos = 0
    $root = Read-JsonValue
    Skip-JsonWhitespace
    if ($script:JsonPos -ne $script:JsonLen) { throw 'trailing data after JSON value' }
    return $root
}

function Get-JsonMember($obj, [string]$key) {
    if ($obj.Kind -cne 'object') { throw 'expected a JSON object at top level' }
    $found = $null
    $count = 0
    foreach ($m in $obj.Members) {
        if ($m.Key -ceq $key) {
            $found = $m.Value
            $count++
        }
    }
    if ($count -ne 1) { throw "member '$key' missing or duplicated" }
    return $found
}

function Get-JsonInteger($obj, [string]$key) {
    $node = Get-JsonMember $obj $key
    if (($node.Kind -cne 'number') -or (-not $node.IsInt)) { throw "$key must be a JSON integer" }
    if ($node.Text -cnotmatch '^(0|[1-9][0-9]{0,3})$') { throw "$key must be an integer in 0..9999" }
    $value = [long]$node.Text
    if ($value -lt 0 -or $value -gt 9999) { throw "$key out of range" }
    return $value
}

# ---------- file helpers ----------

function Read-JsonFile([string]$path) {
    $bytes = [IO.File]::ReadAllBytes($path)
    $skip = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $skip = 3 }
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $fileText = $strictUtf8.GetString($bytes, $skip, $bytes.Length - $skip)
    return [pscustomobject]@{ Bytes = $bytes; Bom = $skip; Text = $fileText }
}

function Assert-RegularFile([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing regular file: $path" }
    $attr = [int][IO.File]::GetAttributes($path)
    if (($attr -band [int][IO.FileAttributes]::ReparsePoint) -ne 0) { throw "link not allowed: $path" }
}

function Test-SameBytes($a, $b) {
    if ($a.Length -ne $b.Length) { return $false }
    for ($i = 0; $i -lt $a.Length; $i++) {
        if ($a[$i] -ne $b[$i]) { return $false }
    }
    return $true
}

# ---------- main ----------

try {
    $argList = @($args)
    if ($argList.Count -ne 1) { throw 'usage: solution.ps1 ROOT' }
    $rootArg = [string]$argList[0]
    if ($rootArg.Length -eq 0) { throw 'ROOT is empty' }
    if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { throw 'ROOT is not a directory' }
    $rootFull = (Get-Item -LiteralPath $rootArg).FullName

    $queuePath = [IO.Path]::Combine($rootFull, 'queue.json')
    $loadsPath = [IO.Path]::Combine($rootFull, 'loads.json')

    Assert-RegularFile $queuePath
    $queueFile = Read-JsonFile $queuePath
    $queueRoot = Read-JsonDocument $queueFile.Text
    $stateNode = Get-JsonMember $queueRoot 'state'
    if ($stateNode.Kind -cne 'string') { throw 'state must be a JSON string' }
    $oldState = $stateNode.Text
    if ($oldState -ceq 'closed') { exit 0 }
    if (-not ($oldState -ceq 'open' -or $oldState -ceq 'full')) { throw 'state must be open, full or closed' }

    Assert-RegularFile $loadsPath
    $loadsFile = Read-JsonFile $loadsPath
    $loadsRoot = Read-JsonDocument $loadsFile.Text
    $left = Get-JsonInteger $loadsRoot 'left'
    $right = Get-JsonInteger $loadsRoot 'right'
    $limit = Get-JsonInteger $loadsRoot 'limit'

    if (($left + $right) -ge $limit) { $newState = 'full' } else { $newState = 'open' }
    if ($newState -ceq $oldState) { exit 0 }

    # byte offsets of the state string literal inside queue.json
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $qText = $queueFile.Text
    $byteStart = $queueFile.Bom + $strictUtf8.GetByteCount($qText.Substring(0, $stateNode.Start))
    $byteEnd = $queueFile.Bom + $strictUtf8.GetByteCount($qText.Substring(0, $stateNode.End))
    $qBytes = $queueFile.Bytes
    if ($qBytes[$byteStart] -ne 0x22 -or $qBytes[$byteEnd - 1] -ne 0x22) { throw 'internal offset error' }

    # re-check the old file content immediately before writing
    $current = [IO.File]::ReadAllBytes($queuePath)
    if (-not (Test-SameBytes $qBytes $current)) { throw 'queue.json changed during check' }

    $newValue = [Text.Encoding]::ASCII.GetBytes('"' + $newState + '"')
    $ms = New-Object System.IO.MemoryStream
    $ms.Write($qBytes, 0, $byteStart)
    $ms.Write($newValue, 0, $newValue.Length)
    $ms.Write($qBytes, $byteEnd, $qBytes.Length - $byteEnd)
    $outBytes = $ms.ToArray()
    $ms.Dispose()
    [IO.File]::WriteAllBytes($queuePath, $outBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
