$ErrorActionPreference = 'Stop'

function Fail([string]$Message) {
    [Console]::Error.WriteLine("error: $Message")
    exit 1
}

$utf8 = New-Object System.Text.UTF8Encoding($false)

function Quote-Arg([string]$Value) {
    if ($Value.Length -gt 0 -and $Value.IndexOfAny([char[]]@(' ', "`t", '"')) -lt 0) { return $Value }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $slashes = 0
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq '\') {
            $slashes++
        }
        elseif ($ch -eq '"') {
            [void]$sb.Append(('\' * ($slashes * 2 + 1)) + '"')
            $slashes = 0
        }
        else {
            [void]$sb.Append(('\' * $slashes) + $ch)
            $slashes = 0
        }
    }
    [void]$sb.Append(('\' * ($slashes * 2)) + '"')
    return $sb.ToString()
}

function Invoke-Afdata {
    param([string[]]$CmdArgs, [byte[]]$StdinBytes = $null)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:AfdataPath
    $psi.Arguments = (($CmdArgs | ForEach-Object { Quote-Arg $_ }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $utf8
    $psi.StandardErrorEncoding = $utf8
    $proc = [System.Diagnostics.Process]::Start($psi)
    try {
        if ($null -ne $StdinBytes) {
            $proc.StandardInput.BaseStream.Write($StdinBytes, 0, $StdinBytes.Length)
        }
    }
    catch {
        # the child may have exited early; its exit status decides
    }
    try { $proc.StandardInput.Close() } catch { }
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()
    $result = [pscustomobject]@{
        Code = $proc.ExitCode
        Out  = [string]$outTask.Result
        Err  = [string]$errTask.Result
    }
    $proc.Dispose()
    return $result
}

# Code-point ordering key: fixed-width uppercase hex per scalar value, so ordinal
# comparison of keys equals Unicode scalar value order. Returns $null for lone surrogates.
function Get-ScalarKey([string]$Text) {
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    while ($i -lt $Text.Length) {
        $c = [int]$Text[$i]
        if ($c -ge 0xD800 -and $c -le 0xDBFF) {
            if ($i + 1 -lt $Text.Length) {
                $lo = [int]$Text[$i + 1]
                if ($lo -ge 0xDC00 -and $lo -le 0xDFFF) {
                    $cp = 0x10000 + (($c - 0xD800) * 1024) + ($lo - 0xDC00)
                    $i += 2
                }
                else { return $null }
            }
            else { return $null }
        }
        elseif ($c -ge 0xDC00 -and $c -le 0xDFFF) {
            return $null
        }
        else {
            $cp = $c
            $i++
        }
        [void]$sb.Append($cp.ToString('X6'))
    }
    return $sb.ToString()
}

function Get-JsonString([string]$Text) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if ($code -eq 0x22) { [void]$sb.Append('\"') }
        elseif ($code -eq 0x5C) { [void]$sb.Append('\\') }
        elseif ($code -eq 0x08) { [void]$sb.Append('\b') }
        elseif ($code -eq 0x0C) { [void]$sb.Append('\f') }
        elseif ($code -eq 0x0A) { [void]$sb.Append('\n') }
        elseif ($code -eq 0x0D) { [void]$sb.Append('\r') }
        elseif ($code -eq 0x09) { [void]$sb.Append('\t') }
        elseif ($code -lt 0x20) { [void]$sb.Append(('\u{0:x4}' -f $code)) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

# ---- main ----

if ($args.Count -lt 1) { Fail 'usage: solution.ps1 ROOT' }
$rootArg = [string]$args[0]

$afdataCmd = Get-Command afdata -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -eq $afdataCmd) { Fail 'afdata not found' }
$script:AfdataPath = $afdataCmd.Source

if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Fail 'ROOT is not a directory' }
$root = (Get-Item -LiteralPath $rootArg -Force).FullName

$settingsPath = Join-Path $root 'settings.json'
if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) { Fail 'settings.json is missing' }
$r = Invoke-Afdata -CmdArgs @('read', $settingsPath, '/enabled', '--require-type', 'boolean', '--raw', '--to', 'text')
if ($r.Code -ne 0) { Fail ("settings.json: " + $r.Out + $r.Err) }
if ($r.Out -ceq 'false') { exit 0 }
if ($r.Out -cne 'true') { Fail 'settings.json enabled is not a boolean' }

$jobsPath = Join-Path $root 'jobs'
if (-not (Test-Path -LiteralPath $jobsPath -PathType Container)) { Fail 'jobs directory is missing' }
$item = Get-Item -LiteralPath $jobsPath -Force
if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail 'jobs is a link' }

$r = Invoke-Afdata -CmdArgs @('file', 'list', $jobsPath)
if ($r.Code -ne 0) { Fail ("file list: " + $r.Out + $r.Err) }
$listDoc = $r.Out | ConvertFrom-Json
if ($listDoc.kind -ne 'result') { Fail 'unexpected file list result' }
$files = @($listDoc.result.value)

$keyToName = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
$keys = New-Object 'System.Collections.Generic.List[string]'

foreach ($entry in $files) {
    $jobFile = [string]$entry
    $leaf = [IO.Path]::GetFileName($jobFile)
    if (-not $leaf.EndsWith('.json', [StringComparison]::Ordinal)) { continue }
    $jobItem = Get-Item -LiteralPath $jobFile -Force
    if ($jobItem.PSIsContainer) { Fail "not a regular file: $leaf" }
    if ($jobItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail "link not allowed: $leaf" }

    $r = Invoke-Afdata -CmdArgs @('read', $jobFile, '/failed', '--require-type', 'boolean', '--raw', '--to', 'text')
    if ($r.Code -ne 0) { Fail ("job $leaf failed: " + $r.Out + $r.Err) }
    $failedText = $r.Out

    $r = Invoke-Afdata -CmdArgs @('read', $jobFile, '/name', '--require-type', 'string', '--raw', '--to', 'text')
    if ($r.Code -ne 0) { Fail ("job $leaf name: " + $r.Out + $r.Err) }
    $name = $r.Out
    if ($name.Length -eq 0) { Fail "job $leaf has an empty name" }

    if ($failedText -ceq 'true') {
        $key = Get-ScalarKey $name
        if ($null -eq $key) { Fail "job $leaf name is not Unicode text" }
        $keys.Add($key)
        if (-not $keyToName.ContainsKey($key)) { $keyToName.Add($key, $name) }
    }
    elseif ($failedText -cne 'false') {
        Fail "job $leaf failed is not a boolean"
    }
}

$keyArray = $keys.ToArray()
[Array]::Sort($keyArray, [StringComparer]::Ordinal)

$parts = New-Object 'System.Collections.Generic.List[string]'
foreach ($k in $keyArray) { $parts.Add((Get-JsonString $keyToName[$k])) }
$json = '{"failed":[' + [string]::Join(',', $parts.ToArray()) + ']}'
$bytes = $utf8.GetBytes($json)

$outPath = Join-Path $root 'failed.json'
$r = Invoke-Afdata -CmdArgs @('read', '-', '/failed', '--require-type', 'array', '--output-file', $outPath, '--replace', '--under', $root) -StdinBytes $bytes
if ($r.Code -ne 0) { Fail ("publish failed: " + $r.Out + $r.Err) }
exit 0
