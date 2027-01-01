$ErrorActionPreference = 'Continue'

function Fail-Run([string]$message) {
    [Console]::Error.WriteLine($message)
    exit 1
}

function Test-LinkItem($item) {
    return (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
}

# Positional arguments only: no param block, so leading dashes are preserved.
if ($args.Count -ne 1) {
    Fail-Run 'usage: solution.ps1 ROOT'
}
$rootArg = [string]$args[0]

if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) {
    Fail-Run 'ROOT is not an existing directory'
}
$rootItem = Get-Item -LiteralPath $rootArg -Force
if (Test-LinkItem $rootItem) {
    Fail-Run 'ROOT is a link'
}
$root = $rootItem.FullName

$file = Join-Path -Path $root -ChildPath 'monitor.toml'
if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
    Fail-Run 'monitor.toml is missing or not a regular file'
}
$fileItem = Get-Item -LiteralPath $file -Force
if (Test-LinkItem $fileItem) {
    Fail-Run 'monitor.toml is a link'
}

# Validate the whole document (parse errors fail here, nothing changed yet).
$docOut = & afdata get $file 2>$null
if ($LASTEXITCODE -ne 0) {
    Fail-Run 'monitor.toml is malformed TOML'
}

# Field must exist and be boolean (wrong type exits 1 in afdata).
$eqOut = & afdata bool equals $file /delivery/alerts/enabled --equals-json true 2>$null
if ($LASTEXITCODE -ne 0) {
    Fail-Run 'delivery.alerts.enabled is missing or not a boolean'
}
$eqJson = ($eqOut -join "`n") | ConvertFrom-Json
if ($eqJson.result.matched -eq $true) {
    Fail-Run 'delivery.alerts.enabled is already true'
}

# Remember exact original bytes for verification and rollback.
$oldBytes = [IO.File]::ReadAllBytes($file)

# Replace the scalar only; afdata preserves surrounding bytes.
$setOut = & afdata set $file /delivery/alerts/enabled --json true --require-existing --require-type boolean --expect /delivery/alerts/enabled --equals-json false 2>$null
if ($LASTEXITCODE -ne 0) {
    Fail-Run 'failed to set delivery.alerts.enabled'
}

$newBytes = [IO.File]::ReadAllBytes($file)

# Verify exactly one "false" became "true" and every other byte is unchanged.
$ok = $true
$p = 0
while ($p -lt $oldBytes.Length -and $p -lt $newBytes.Length -and $oldBytes[$p] -eq $newBytes[$p]) { $p++ }
$falseBytes = [Text.Encoding]::ASCII.GetBytes('false')
$trueBytes = [Text.Encoding]::ASCII.GetBytes('true')
if ($newBytes.Length -ne ($oldBytes.Length - 1)) { $ok = $false }
if ($ok) {
    for ($i = 0; $i -lt 5; $i++) {
        if ($p + $i -ge $oldBytes.Length -or $oldBytes[$p + $i] -ne $falseBytes[$i]) { $ok = $false }
    }
    for ($i = 0; $i -lt 4; $i++) {
        if ($p + $i -ge $newBytes.Length -or $newBytes[$p + $i] -ne $trueBytes[$i]) { $ok = $false }
    }
}
if ($ok) {
    $tail = $oldBytes.Length - ($p + 5)
    for ($k = 0; $k -lt $tail; $k++) {
        if ($oldBytes[$p + 5 + $k] -ne $newBytes[$p + 4 + $k]) { $ok = $false; break }
    }
}
if (-not $ok) {
    [IO.File]::WriteAllBytes($file, $oldBytes)
    Fail-Run 'verification failed; original bytes restored'
}

exit 0
