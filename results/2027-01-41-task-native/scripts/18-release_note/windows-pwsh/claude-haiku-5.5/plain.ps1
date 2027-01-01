$ErrorActionPreference = 'Stop'

# Minimal strict JSON scanner. Works on $script:S with position $script:P.
$script:S = ''
$script:P = 0
$script:N = 0
$script:LastStr = ''
$script:LastKind = ''
$script:Members = $null
$script:NumRe = New-Object System.Text.RegularExpressions.Regex('\G-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?')

function Invalid { throw 'invalid input' }

function Skip-Ws {
    while ($script:P -lt $script:N) {
        $c = $script:S[$script:P]
        if ($c -eq ' ' -or $c -eq [char]9 -or $c -eq [char]10 -or $c -eq [char]13) { $script:P++ } else { break }
    }
}

function Read-Str {
    if ($script:P -ge $script:N -or $script:S[$script:P] -ne '"') { Invalid }
    $script:P++
    $sb = New-Object System.Text.StringBuilder
    while ($true) {
        if ($script:P -ge $script:N) { Invalid }
        $c = $script:S[$script:P]
        if ($c -eq '"') { $script:P++; break }
        if ([int]$c -lt 32) { Invalid }
        if ($c -ne '\') { [void]$sb.Append($c); $script:P++; continue }
        if ($script:P + 1 -ge $script:N) { Invalid }
        $e = [string]$script:S[$script:P + 1]
        $adv = 2
        switch -CaseSensitive ($e) {
            '"' { [void]$sb.Append('"') }
            '\' { [void]$sb.Append('\') }
            '/' { [void]$sb.Append('/') }
            'b' { [void]$sb.Append([char]8) }
            'f' { [void]$sb.Append([char]12) }
            'n' { [void]$sb.Append([char]10) }
            'r' { [void]$sb.Append([char]13) }
            't' { [void]$sb.Append([char]9) }
            'u' {
                if ($script:P + 5 -ge $script:N) { Invalid }
                $hex = $script:S.Substring($script:P + 2, 4)
                if ($hex -cnotmatch '\A[0-9A-Fa-f]{4}\z') { Invalid }
                [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                $adv = 6
            }
            default { Invalid }
        }
        $script:P += $adv
    }
    $script:LastStr = $sb.ToString()
}

function Read-Lit([string]$word, [string]$kind) {
    if ($script:P + $word.Length -gt $script:N -or $script:S.Substring($script:P, $word.Length) -cne $word) { Invalid }
    $script:P += $word.Length
    $script:LastKind = $kind
}

function Read-Num {
    $m = $script:NumRe.Match($script:S, $script:P)
    if (-not $m.Success -or $m.Index -ne $script:P -or $m.Length -eq 0) { Invalid }
    $script:P += $m.Length
    $script:LastKind = 'number'
}

function Read-Object {
    $script:P++
    Skip-Ws
    if ($script:P -lt $script:N -and $script:S[$script:P] -eq '}') { $script:P++; return }
    while ($true) {
        Skip-Ws
        Read-Str
        Skip-Ws
        if ($script:P -ge $script:N -or $script:S[$script:P] -ne ':') { Invalid }
        $script:P++
        Skip-Ws
        Read-Value
        Skip-Ws
        if ($script:P -ge $script:N) { Invalid }
        $d = $script:S[$script:P]
        if ($d -eq ',') { $script:P++; continue }
        if ($d -eq '}') { $script:P++; return }
        Invalid
    }
}

function Read-Array {
    $script:P++
    Skip-Ws
    if ($script:P -lt $script:N -and $script:S[$script:P] -eq ']') { $script:P++; return }
    while ($true) {
        Skip-Ws
        Read-Value
        Skip-Ws
        if ($script:P -ge $script:N) { Invalid }
        $d = $script:S[$script:P]
        if ($d -eq ',') { $script:P++; continue }
        if ($d -eq ']') { $script:P++; return }
        Invalid
    }
}

function Read-Value {
    if ($script:P -ge $script:N) { Invalid }
    $c = $script:S[$script:P]
    if ($c -eq '{') { Read-Object; $script:LastKind = 'object' }
    elseif ($c -eq '[') { Read-Array; $script:LastKind = 'array' }
    elseif ($c -eq '"') { Read-Str; $script:LastKind = 'string' }
    elseif ($c -eq 't') { Read-Lit 'true' 'true' }
    elseif ($c -eq 'f') { Read-Lit 'false' 'false' }
    elseif ($c -eq 'n') { Read-Lit 'null' 'null' }
    elseif ($c -eq '-' -or ([int]$c -ge 48 -and [int]$c -le 57)) { Read-Num }
    else { Invalid }
}

function Read-Top {
    $script:P = 0
    if ($script:N -gt 0 -and [int]$script:S[0] -eq 0xFEFF) { $script:P = 1 }
    Skip-Ws
    if ($script:P -ge $script:N -or $script:S[$script:P] -ne '{') { Invalid }
    $script:P++
    $script:Members = New-Object System.Collections.ArrayList
    Skip-Ws
    if ($script:P -lt $script:N -and $script:S[$script:P] -eq '}') {
        $script:P++
    }
    else {
        while ($true) {
            Skip-Ws
            Read-Str
            $key = $script:LastStr
            Skip-Ws
            if ($script:P -ge $script:N -or $script:S[$script:P] -ne ':') { Invalid }
            $script:P++
            Skip-Ws
            $vs = $script:P
            Read-Value
            $ve = $script:P
            [void]$script:Members.Add([pscustomobject]@{ Key = $key; Kind = $script:LastKind; Start = $vs; End = $ve })
            Skip-Ws
            if ($script:P -ge $script:N) { Invalid }
            $d = $script:S[$script:P]
            if ($d -eq ',') { $script:P++; continue }
            if ($d -eq '}') { $script:P++; break }
            Invalid
        }
    }
    Skip-Ws
    if ($script:P -ne $script:N) { Invalid }
}

try {
    if ($args.Count -ne 2) { Invalid }
    $rootArg = [string]$args[0]
    $version = [string]$args[1]
    if ([string]::IsNullOrEmpty($rootArg)) { Invalid }
    if ($version -cnotmatch '\A[0-9]+(\.[0-9]+)*\z') { Invalid }

    $cwd = (Get-Location).ProviderPath
    $rootFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($cwd, $rootArg))
    if (-not [System.IO.Directory]::Exists($rootFull)) { Invalid }
    $rattr = [System.IO.File]::GetAttributes($rootFull)
    if (($rattr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Invalid }

    $pkg = [System.IO.Path]::Combine($rootFull, 'package.json')
    if (-not [System.IO.File]::Exists($pkg)) { Invalid }
    $pattr = [System.IO.File]::GetAttributes($pkg)
    if (($pattr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Invalid }

    $bytes = [System.IO.File]::ReadAllBytes($pkg)
    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    $script:S = $enc.GetString($bytes)
    if ([Convert]::ToBase64String($enc.GetBytes($script:S)) -ne [Convert]::ToBase64String($bytes)) { Invalid }
    $script:N = $script:S.Length

    Read-Top

    $priv = @($script:Members | Where-Object { $_.Key -ceq 'private' })
    $vers = @($script:Members | Where-Object { $_.Key -ceq 'version' })
    if ($priv.Count -ne 1 -or $priv[0].Kind -ne 'true') { Invalid }
    if ($vers.Count -ne 1 -or $vers[0].Kind -ne 'string') { Invalid }
    $v = $vers[0]

    $newText = $script:S.Substring(0, $v.Start) + '"' + $version + '"' + $script:S.Substring($v.End)
    [System.IO.File]::WriteAllBytes($pkg, $enc.GetBytes($newText))
    exit 0
}
catch {
    exit 1
}
