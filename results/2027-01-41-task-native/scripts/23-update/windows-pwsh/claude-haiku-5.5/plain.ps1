Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:J = ''
$script:P = 0
$script:Top = $null
$script:Argv = @($args)
$script:StrictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
$script:PlainUtf8 = New-Object System.Text.UTF8Encoding($false)
$script:NumRe = New-Object System.Text.RegularExpressions.Regex('\G-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?')

function Stop-Invalid {
    param([string]$Message)
    throw ('invalid: ' + $Message)
}

function Skip-Ws {
    while ($script:P -lt $script:J.Length) {
        $c = [int][char]$script:J[$script:P]
        if ($c -eq 32 -or $c -eq 9 -or $c -eq 10 -or $c -eq 13) { $script:P++ } else { break }
    }
}

function Peek-Char {
    if ($script:P -ge $script:J.Length) { Stop-Invalid 'unexpected end of JSON' }
    return [int][char]$script:J[$script:P]
}

function Read-JsonString {
    if ((Peek-Char) -ne 34) { Stop-Invalid 'expected string' }
    $script:P++
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        $c = Peek-Char
        $script:P++
        if ($c -eq 34) { break }
        if ($c -lt 32) { Stop-Invalid 'control character in string' }
        if ($c -ne 92) { [void]$sb.Append([char]$c); continue }
        $e = Peek-Char
        $script:P++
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
                if (($script:P + 4) -gt $script:J.Length) { Stop-Invalid 'bad unicode escape' }
                $hex = $script:J.Substring($script:P, 4)
                if ($hex -notmatch '\A[0-9A-Fa-f]{4}\z') { Stop-Invalid 'bad unicode escape' }
                [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                $script:P += 4
            }
            default { Stop-Invalid 'bad escape' }
        }
    }
    return $sb.ToString()
}

function Read-JsonNumber {
    $m = $script:NumRe.Match($script:J, $script:P)
    if (-not $m.Success) { Stop-Invalid 'bad number' }
    $script:P = $m.Index + $m.Length
}

function Read-Literal {
    param([string]$Word)
    if (($script:P + $Word.Length) -gt $script:J.Length -or [string]::CompareOrdinal($script:J, $script:P, $Word, 0, $Word.Length) -ne 0) {
        Stop-Invalid 'bad literal'
    }
    $script:P += $Word.Length
}

function Read-JsonValue {
    param([bool]$Top)
    Skip-Ws
    $c = Peek-Char
    if ($c -eq 123) { Read-JsonObject $Top; return 'object' }
    if ($c -eq 91) { Read-JsonArray; return 'array' }
    if ($c -eq 34) { $null = Read-JsonString; return 'string' }
    if ($c -eq 116) { Read-Literal 'true'; return 'literal' }
    if ($c -eq 102) { Read-Literal 'false'; return 'literal' }
    if ($c -eq 110) { Read-Literal 'null'; return 'literal' }
    if ($c -eq 45 -or ($c -ge 48 -and $c -le 57)) { Read-JsonNumber; return 'number' }
    Stop-Invalid 'unexpected character'
}

function Read-JsonObject {
    param([bool]$Top)
    $script:P++
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    Skip-Ws
    if ((Peek-Char) -eq 125) { $script:P++; return }
    while ($true) {
        Skip-Ws
        $key = Read-JsonString
        if (-not $seen.Add($key)) { Stop-Invalid 'duplicate key' }
        Skip-Ws
        if ((Peek-Char) -ne 58) { Stop-Invalid 'expected colon' }
        $script:P++
        Skip-Ws
        $start = $script:P
        $type = Read-JsonValue $false
        $end = $script:P
        if ($Top) {
            [void]$script:Top.Add([pscustomobject]@{ Key = $key; Type = $type; Start = $start; End = $end })
        }
        Skip-Ws
        $c = Peek-Char
        $script:P++
        if ($c -eq 44) { continue }
        if ($c -eq 125) { return }
        Stop-Invalid 'expected comma or brace'
    }
}

function Read-JsonArray {
    $script:P++
    Skip-Ws
    if ((Peek-Char) -eq 93) { $script:P++; return }
    while ($true) {
        $null = Read-JsonValue $false
        Skip-Ws
        $c = Peek-Char
        $script:P++
        if ($c -eq 44) { continue }
        if ($c -eq 93) { return }
        Stop-Invalid 'expected comma or bracket'
    }
}

function Assert-Plain {
    param([string]$Path)
    $item = Get-Item -LiteralPath $Path -Force
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Stop-Invalid 'links are not allowed' }
}

function Invoke-Main {
    param([string[]]$ArgList)
    if ($ArgList.Count -ne 2) { Stop-Invalid 'usage: solution.ps1 ROOT VERSION' }
    $rootArg = [string]$ArgList[0]
    $version = [string]$ArgList[1]
    if ($rootArg.Length -eq 0) { Stop-Invalid 'empty ROOT' }
    if (-not [regex]::IsMatch($version, '\A[0-9]+(\.[0-9]+)+\z')) { Stop-Invalid 'malformed VERSION' }

    $base = (Get-Location).ProviderPath
    $rootFull = [IO.Path]::GetFullPath([IO.Path]::Combine($base, $rootArg))
    if (-not (Test-Path -LiteralPath $rootFull -PathType Container)) { Stop-Invalid 'ROOT is not a directory' }
    Assert-Plain $rootFull

    $plans = @()
    foreach ($name in @('app.json', 'lib.json')) {
        $path = [IO.Path]::Combine($rootFull, $name)
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Stop-Invalid ("missing file " + $name) }
        Assert-Plain $path
        $bytes = [IO.File]::ReadAllBytes($path)
        $text = $script:StrictUtf8.GetString($bytes)

        $script:J = $text
        $script:P = 0
        $script:Top = New-Object System.Collections.ArrayList
        if ($text.Length -gt 0 -and [int][char]$text[0] -eq 0xFEFF) { $script:P = 1 }
        $rootType = Read-JsonValue $true
        if ($rootType -ne 'object') { Stop-Invalid ("top-level value not an object in " + $name) }
        Skip-Ws
        if ($script:P -ne $text.Length) { Stop-Invalid ("trailing data in " + $name) }

        $hits = @($script:Top | Where-Object { $_.Key -ceq 'version' })
        if ($hits.Count -ne 1) { Stop-Invalid ("version missing or duplicated in " + $name) }
        if ($hits[0].Type -ne 'string') { Stop-Invalid ("version not a string in " + $name) }

        $newText = $text.Substring(0, $hits[0].Start) + '"' + $version + '"' + $text.Substring($hits[0].End)
        $plans += [pscustomobject]@{ Path = $path; Old = $bytes; New = $script:PlainUtf8.GetBytes($newText) }
    }

    $written = @()
    try {
        foreach ($plan in $plans) {
            [IO.File]::WriteAllBytes($plan.Path, $plan.New)
            $written += $plan
        }
    } catch {
        foreach ($done in $written) { [IO.File]::WriteAllBytes($done.Path, $done.Old) }
        throw
    }
}

try {
    Invoke-Main $script:Argv
    exit 0
} catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
