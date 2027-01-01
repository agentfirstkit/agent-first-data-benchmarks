# solution.ps1 - reconcile the alert phase in ROOT/ticket.json
# Usage: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1 ROOT
# Exit 0 = success (changed or already correct), 1 = invalid input, 2 = usage error.

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$numRe = New-Object System.Text.RegularExpressions.Regex '\G-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?'

function Skip-Ws([hashtable]$st) {
    $s = $st.S
    $i = $st.I
    while ($i -lt $s.Length) {
        $c = [int]$s[$i]
        if ($c -eq 32 -or $c -eq 9 -or $c -eq 13 -or $c -eq 10) { $i = $i + 1 } else { break }
    }
    $st.I = $i
}

function New-Node([string]$type, $value, [int]$start, [int]$end, $members) {
    return [pscustomobject]@{ T = $type; V = $value; S = $start; E = $end; M = $members }
}

function Read-JsonString([hashtable]$st) {
    $s = $st.S
    $i = $st.I
    if ($i -ge $s.Length -or [int]$s[$i] -ne 34) { throw 'expected string' }
    $i = $i + 1
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($i -ge $s.Length) { throw 'unterminated string' }
        $code = [int]$s[$i]
        if ($code -eq 34) { $i = $i + 1; break }
        if ($code -lt 32) { throw 'control character in string' }
        if ($code -eq 92) {
            if ($i + 1 -ge $s.Length) { throw 'bad escape' }
            $e = [int]$s[$i + 1]
            switch ($e) {
                34 { [void]$sb.Append('"') }
                92 { [void]$sb.Append('\') }
                47 { [void]$sb.Append('/') }
                98 { [void]$sb.Append([char]8) }
                102 { [void]$sb.Append([char]12) }
                110 { [void]$sb.Append([char]10) }
                114 { [void]$sb.Append([char]13) }
                116 { [void]$sb.Append([char]9) }
                117 {
                    if ($i + 5 -ge $s.Length) { throw 'bad unicode escape' }
                    $hex = $s.Substring($i + 2, 4)
                    if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { throw 'bad unicode escape' }
                    [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                    $i = $i + 4
                }
                default { throw 'bad escape' }
            }
            $i = $i + 2
        } else {
            [void]$sb.Append($s[$i])
            $i = $i + 1
        }
    }
    $st.I = $i
    return $sb.ToString()
}

function Read-JsonValue([hashtable]$st) {
    Skip-Ws $st
    $s = $st.S
    $i = $st.I
    if ($i -ge $s.Length) { throw 'unexpected end of input' }
    $c = [int]$s[$i]

    if ($c -eq 123) {
        $members = New-Object System.Collections.ArrayList
        $st.I = $i + 1
        Skip-Ws $st
        if ($st.I -lt $s.Length -and [int]$s[$st.I] -eq 125) {
            $st.I = $st.I + 1
        } else {
            while ($true) {
                Skip-Ws $st
                $key = Read-JsonString $st
                Skip-Ws $st
                if ($st.I -ge $s.Length -or [int]$s[$st.I] -ne 58) { throw 'expected colon' }
                $st.I = $st.I + 1
                $val = Read-JsonValue $st
                [void]$members.Add([pscustomobject]@{ K = $key; V = $val })
                Skip-Ws $st
                if ($st.I -ge $s.Length) { throw 'unterminated object' }
                $d = [int]$s[$st.I]
                $st.I = $st.I + 1
                if ($d -eq 125) { break }
                if ($d -ne 44) { throw 'expected comma in object' }
            }
        }
        return (New-Node 'obj' $null $i $st.I $members)
    }

    if ($c -eq 91) {
        $st.I = $i + 1
        Skip-Ws $st
        if ($st.I -lt $s.Length -and [int]$s[$st.I] -eq 93) {
            $st.I = $st.I + 1
        } else {
            while ($true) {
                [void](Read-JsonValue $st)
                Skip-Ws $st
                if ($st.I -ge $s.Length) { throw 'unterminated array' }
                $d = [int]$s[$st.I]
                $st.I = $st.I + 1
                if ($d -eq 93) { break }
                if ($d -ne 44) { throw 'expected comma in array' }
            }
        }
        return (New-Node 'arr' $null $i $st.I $null)
    }

    if ($c -eq 34) {
        $str = Read-JsonString $st
        return (New-Node 'str' $str $i $st.I $null)
    }

    foreach ($lit in @('true', 'false', 'null')) {
        if (($s.Length - $i) -ge $lit.Length -and [string]::CompareOrdinal($s, $i, $lit, 0, $lit.Length) -eq 0) {
            $st.I = $i + $lit.Length
            if ($lit -eq 'null') { return (New-Node 'null' $null $i $st.I $null) }
            return (New-Node 'bool' ($lit -eq 'true') $i $st.I $null)
        }
    }

    if ($c -eq 45 -or ($c -ge 48 -and $c -le 57)) {
        $m = $numRe.Match($s, $i)
        if (-not $m.Success) { throw 'bad number' }
        $st.I = $i + $m.Length
        return (New-Node 'num' $null $i $st.I $null)
    }

    throw 'unexpected character'
}

function Read-JsonFile([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing file: $path" }
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $off = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $off = 3 }
    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $enc.GetString($bytes, $off, $bytes.Length - $off)
    $st = @{ S = $text; I = 0 }
    $node = Read-JsonValue $st
    Skip-Ws $st
    if ($st.I -ne $text.Length) { throw 'trailing data after JSON value' }
    if ($node.T -ne 'obj') { throw "top-level value is not an object: $path" }
    return [pscustomobject]@{ Path = $path; Bytes = $bytes; Off = $off; Text = $text; Root = $node }
}

function Get-TopMember($obj, [string]$name) {
    $found = $null
    foreach ($m in $obj.M) {
        if ($m.K -ceq $name) {
            if ($null -ne $found) { throw "duplicate key: $name" }
            $found = $m
        }
    }
    return $found
}

function Get-BoolField($obj, [string]$name) {
    $m = Get-TopMember $obj $name
    if ($null -eq $m) { throw "missing field: $name" }
    if ($m.V.T -ne 'bool') { throw "field is not boolean: $name" }
    return [bool]$m.V.V
}

try {
    if ($args.Count -ne 1) {
        [Console]::Error.WriteLine('usage: solution.ps1 ROOT')
        exit 2
    }
    $rootArg = [string]$args[0]
    if ($rootArg.Length -eq 0) { throw 'empty ROOT' }
    $base = (Get-Location).ProviderPath
    $root = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($base, $rootArg))
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { throw "ROOT is not a directory: $root" }

    $ticketPath = [System.IO.Path]::Combine($root, 'ticket.json')
    $ticket = Read-JsonFile $ticketPath

    $phaseM = Get-TopMember $ticket.Root 'phase'
    if ($null -eq $phaseM) { throw 'missing field: phase' }
    if ($phaseM.V.T -ne 'str') { throw 'phase is not a string' }
    $phase = [string]$phaseM.V.V

    if ($phase -ceq 'closed') { exit 0 }
    if ($phase -cne 'open' -and $phase -cne 'paged') { throw "unsupported phase: $phase" }

    $sig = Read-JsonFile ([System.IO.Path]::Combine($root, 'signals.json'))
    $critical = Get-BoolField $sig.Root 'critical'
    $muted = Get-BoolField $sig.Root 'muted'

    if ($muted) {
        $target = 'open'
    } elseif ($critical) {
        $target = 'paged'
    } else {
        $east = Read-JsonFile ([System.IO.Path]::Combine($root, 'east.json'))
        $eastDown = Get-BoolField $east.Root 'down'
        $west = Read-JsonFile ([System.IO.Path]::Combine($root, 'west.json'))
        $westDown = Get-BoolField $west.Root 'down'
        if ($eastDown -and $westDown) { $target = 'paged' } else { $target = 'open' }
    }

    if ($target -ceq $phase) { exit 0 }

    if ($phase -ceq 'paged') {
        $ack = Get-TopMember $ticket.Root 'acknowledged'
        if ($null -eq $ack) { throw 'missing field: acknowledged' }
        if ($ack.V.T -ne 'bool' -or $ack.V.V -ne $true) { throw 'alert not acknowledged' }
    }

    $tok = $phaseM.V
    $newText = $ticket.Text.Substring(0, $tok.S) + '"' + $target + '"' + $ticket.Text.Substring($tok.E)
    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    $body = $enc.GetBytes($newText)
    $all = [byte[]]::new($ticket.Off + $body.Length)
    if ($ticket.Off -gt 0) { [Array]::Copy($ticket.Bytes, 0, $all, 0, $ticket.Off) }
    [Array]::Copy($body, 0, $all, $ticket.Off, $body.Length)
    [System.IO.File]::WriteAllBytes($ticketPath, $all)
    exit 0
} catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
