$ErrorActionPreference = 'Stop'

function Stop-Run {
    param([string]$Message, [int]$Code = 1)
    [Console]::Error.WriteLine($Message)
    exit $Code
}

function Test-LinkItem {
    param($Item)
    return (($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Invoke-AfData {
    param([string[]]$CliArgs)
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $lines = & afdata @CliArgs 2>$null
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prevPref
    return [pscustomobject]@{ Code = $code; Text = (@($lines) -join "`n") }
}

# ---- minimal TOML locator working on a Latin-1 view (1 char = 1 byte) ----
$script:txt = ''
$script:len = 0
$script:pos = 0

function Skip-Ws {
    while ($script:pos -lt $script:len -and ($script:txt[$script:pos] -eq ' ' -or $script:txt[$script:pos] -eq "`t")) {
        $script:pos++
    }
}

function Test-At {
    param([string]$Lit)
    if ($script:pos + $Lit.Length -gt $script:len) { return $false }
    return ([string]::CompareOrdinal($script:txt, $script:pos, $Lit, 0, $Lit.Length) -eq 0)
}

function Expect-Char {
    param([char]$Ch)
    if ($script:pos -ge $script:len -or $script:txt[$script:pos] -ne $Ch) { throw "expected $Ch at $($script:pos)" }
    $script:pos++
}

function Read-KeySegment {
    Skip-Ws
    if ($script:pos -ge $script:len) { throw 'eof in key' }
    $c = $script:txt[$script:pos]
    $sb = New-Object System.Text.StringBuilder
    if ($c -eq '"') {
        $script:pos++
        while ($true) {
            if ($script:pos -ge $script:len) { throw 'eof in key' }
            $ch = $script:txt[$script:pos]
            if ($ch -eq '"') { $script:pos++; break }
            if ($ch -eq "`n" -or $ch -eq "`r") { throw 'newline in key' }
            if ($ch -eq '\') {
                $e = $script:txt[$script:pos + 1]
                $script:pos += 2
                switch -CaseSensitive ($e) {
                    'b' { [void]$sb.Append([char]8) }
                    't' { [void]$sb.Append("`t") }
                    'n' { [void]$sb.Append("`n") }
                    'f' { [void]$sb.Append([char]12) }
                    'r' { [void]$sb.Append("`r") }
                    '"' { [void]$sb.Append('"') }
                    '\' { [void]$sb.Append('\') }
                    'u' {
                        $cp = [Convert]::ToInt32($script:txt.Substring($script:pos, 4), 16); $script:pos += 4
                        if ($cp -le 0xFFFF) { [void]$sb.Append([char]$cp) } else { [void]$sb.Append('?') }
                    }
                    'U' {
                        $cp = [Convert]::ToInt32($script:txt.Substring($script:pos, 8), 16); $script:pos += 8
                        if ($cp -le 0xFFFF) { [void]$sb.Append([char]$cp) } else { [void]$sb.Append('?') }
                    }
                    default { throw 'bad escape in key' }
                }
                continue
            }
            [void]$sb.Append($ch)
            $script:pos++
        }
    }
    elseif ($c -eq "'") {
        $script:pos++
        while ($true) {
            if ($script:pos -ge $script:len) { throw 'eof in key' }
            $ch = $script:txt[$script:pos]
            if ($ch -eq "'") { $script:pos++; break }
            if ($ch -eq "`n" -or $ch -eq "`r") { throw 'newline in key' }
            [void]$sb.Append($ch)
            $script:pos++
        }
    }
    else {
        while ($script:pos -lt $script:len) {
            $ch = $script:txt[$script:pos]
            if (($ch -ge 'a' -and $ch -le 'z') -or ($ch -ge 'A' -and $ch -le 'Z') -or ($ch -ge '0' -and $ch -le '9') -or $ch -eq '_' -or $ch -eq '-') {
                [void]$sb.Append($ch)
                $script:pos++
            } else { break }
        }
        if ($sb.Length -eq 0) { throw "bad key at $($script:pos)" }
    }
    return $sb.ToString()
}

function Read-KeyPath {
    $list = New-Object 'System.Collections.Generic.List[string]'
    $list.Add((Read-KeySegment))
    while ($true) {
        Skip-Ws
        if ($script:pos -lt $script:len -and $script:txt[$script:pos] -eq '.') {
            $script:pos++
            $list.Add((Read-KeySegment))
        } else { break }
    }
    return ,$list
}

function Skip-BasicString {
    # at opening quote, single-line
    $script:pos++
    while ($true) {
        if ($script:pos -ge $script:len) { throw 'eof in string' }
        $ch = $script:txt[$script:pos]
        if ($ch -eq '\') { $script:pos += 2; continue }
        if ($ch -eq '"') { $script:pos++; return }
        if ($ch -eq "`n") { throw 'newline in string' }
        $script:pos++
    }
}

function Skip-LiteralString {
    $script:pos++
    while ($true) {
        if ($script:pos -ge $script:len) { throw 'eof in string' }
        $ch = $script:txt[$script:pos]
        if ($ch -eq "'") { $script:pos++; return }
        if ($ch -eq "`n") { throw 'newline in string' }
        $script:pos++
    }
}

function Skip-MultiString {
    param([string]$Delim, [bool]$Basic)
    $script:pos += 3
    while ($true) {
        if ($script:pos -ge $script:len) { throw 'eof in multiline string' }
        if ($Basic -and $script:txt[$script:pos] -eq '\') { $script:pos += 2; continue }
        if (Test-At $Delim) {
            $script:pos += 3
            $extra = 0
            while ($extra -lt 2 -and $script:pos -lt $script:len -and $script:txt[$script:pos] -eq $Delim[0]) {
                $script:pos++; $extra++
            }
            return
        }
        $script:pos++
    }
}

function Skip-Value {
    if ($script:pos -ge $script:len) { throw 'eof in value' }
    $c = $script:txt[$script:pos]
    if ($c -eq '"') {
        if (Test-At '"""') { Skip-MultiString -Delim '"""' -Basic $true } else { Skip-BasicString }
        return
    }
    if ($c -eq "'") {
        if (Test-At "'''") { Skip-MultiString -Delim "'''" -Basic $false } else { Skip-LiteralString }
        return
    }
    if ($c -eq '[' -or $c -eq '{') {
        $depth = 0
        while ($true) {
            if ($script:pos -ge $script:len) { throw 'eof in composite value' }
            $ch = $script:txt[$script:pos]
            if ($ch -eq '"') {
                if (Test-At '"""') { Skip-MultiString -Delim '"""' -Basic $true } else { Skip-BasicString }
                continue
            }
            if ($ch -eq "'") {
                if (Test-At "'''") { Skip-MultiString -Delim "'''" -Basic $false } else { Skip-LiteralString }
                continue
            }
            if ($ch -eq '#') {
                while ($script:pos -lt $script:len -and $script:txt[$script:pos] -ne "`n") { $script:pos++ }
                continue
            }
            if ($ch -eq '[' -or $ch -eq '{') { $depth++ }
            elseif ($ch -eq ']' -or $ch -eq '}') {
                $depth--
                if ($depth -eq 0) { $script:pos++; return }
            }
            $script:pos++
        }
    }
    while ($script:pos -lt $script:len) {
        $ch = $script:txt[$script:pos]
        if ($ch -eq "`n" -or $ch -eq "`r" -or $ch -eq '#') { break }
        $script:pos++
    }
}

# Returns the byte offset of the 'false' token for the target key, or throws.
function Find-FalseOffset {
    param([string]$Text, [string[]]$Target)
    $script:txt = $Text
    $script:len = $Text.Length
    $script:pos = 0
    $table = New-Object 'System.Collections.Generic.List[string]'
    $hits = New-Object 'System.Collections.Generic.List[int]'
    while ($script:pos -lt $script:len) {
        $c = $script:txt[$script:pos]
        if ($c -eq ' ' -or $c -eq "`t" -or $c -eq "`r" -or $c -eq "`n") { $script:pos++; continue }
        if ($c -eq '#') {
            while ($script:pos -lt $script:len -and $script:txt[$script:pos] -ne "`n") { $script:pos++ }
            continue
        }
        if ($c -eq '[') {
            $script:pos++
            if ($script:pos -lt $script:len -and $script:txt[$script:pos] -eq '[') { $script:pos++ ; $isArr = $true } else { $isArr = $false }
            $table = Read-KeyPath
            Skip-Ws
            Expect-Char ']'
            if ($isArr) { Expect-Char ']' }
            continue
        }
        $keys = Read-KeyPath
        Skip-Ws
        Expect-Char '='
        Skip-Ws
        $vs = $script:pos
        $full = New-Object 'System.Collections.Generic.List[string]'
        $full.AddRange($table)
        $full.AddRange($keys)
        $isTarget = ($full.Count -eq $Target.Count)
        if ($isTarget) {
            for ($i = 0; $i -lt $Target.Count; $i++) {
                if ($full[$i] -cne $Target[$i]) { $isTarget = $false; break }
            }
        }
        if ($isTarget) {
            $ok = ($vs + 5 -le $script:len) -and ($script:txt.Substring($vs, 5) -ceq 'false')
            if ($ok -and $vs + 5 -lt $script:len) {
                $nx = $script:txt[$vs + 5]
                if (-not ($nx -eq ' ' -or $nx -eq "`t" -or $nx -eq "`r" -or $nx -eq "`n" -or $nx -eq '#')) { $ok = $false }
            }
            if (-not $ok) { throw 'target value is not a bare false token' }
            $hits.Add($vs)
        }
        Skip-Value
    }
    if ($hits.Count -ne 1) { throw "expected exactly one target key, found $($hits.Count)" }
    return $hits[0]
}

# ---- main ----
if ($args.Count -ne 1) { Stop-Run 'usage: solution.ps1 ROOT' 2 }
$rootArg = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArg)) { Stop-Run 'ROOT is empty' 2 }
if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Stop-Run 'ROOT is not a directory' }
$rootItem = Get-Item -LiteralPath $rootArg -Force
if (Test-LinkItem $rootItem) { Stop-Run 'ROOT is a link' }

$target = [IO.Path]::Combine($rootItem.FullName, 'monitor.toml')
if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { Stop-Run 'monitor.toml missing or not a regular file' }
$fileItem = Get-Item -LiteralPath $target -Force
if (Test-LinkItem $fileItem) { Stop-Run 'monitor.toml is a link' }

# afdata validates TOML syntax, path presence and the boolean type
$probe = Invoke-AfData @('read', $target, '/delivery/alerts/enabled', '--raw')
if ($probe.Code -ne 0) { Stop-Run 'monitor.toml malformed or delivery.alerts.enabled missing' }
if ($probe.Text -ceq 'true') { exit 0 }
if ($probe.Text -cne 'false') { Stop-Run 'delivery.alerts.enabled is not a boolean' }

$orig = [IO.File]::ReadAllBytes($target)
$latin = [Text.Encoding]::GetEncoding(28591)
$text = $latin.GetString($orig)
try {
    $offset = Find-FalseOffset -Text $text -Target @('delivery', 'alerts', 'enabled')
} catch {
    Stop-Run ('cannot locate boolean token: ' + $_.Exception.Message)
}

$newText = $text.Substring(0, $offset) + 'true' + $text.Substring($offset + 5)
$newBytes = $latin.GetBytes($newText)
[IO.File]::WriteAllBytes($target, $newBytes)

$check = Invoke-AfData @('read', $target, '/delivery/alerts/enabled', '--raw')
if ($check.Code -ne 0 -or $check.Text -cne 'true') {
    [IO.File]::WriteAllBytes($target, $orig)
    Stop-Run 'verification failed; original restored'
}
exit 0
