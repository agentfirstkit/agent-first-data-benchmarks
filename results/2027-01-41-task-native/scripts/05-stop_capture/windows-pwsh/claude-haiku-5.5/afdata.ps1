$ErrorActionPreference = 'Stop'

# Usage: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1 ROOT
# Changes audio.capture from true to false in ROOT\recording.yaml.
# Exit 0 on success. Any invalid input exits nonzero and leaves every file unchanged.

function Write-Failure {
    param([string]$Message)
    [Console]::Error.WriteLine('error: ' + $Message)
    exit 1
}

function Test-ReparsePoint {
    param([string]$LiteralPath)
    $item = Get-Item -LiteralPath $LiteralPath -Force
    return (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Test-EditedBytes {
    param([byte[]]$Original, [byte[]]$Edited)
    # "true" -> "false" grows the file by exactly one byte.
    if ($Edited.Length -ne ($Original.Length + 1)) { return $false }
    $p = 0
    while ($p -lt $Original.Length -and $Original[$p] -eq $Edited[$p]) { $p++ }
    if ($p -ge $Original.Length) { return $false }
    $oldToken = [Text.Encoding]::ASCII.GetBytes('true')
    $newToken = [Text.Encoding]::ASCII.GetBytes('false')
    for ($i = 0; $i -lt 4; $i++) {
        if ($Original[$p + $i] -ne $oldToken[$i]) { return $false }
    }
    for ($i = 0; $i -lt 5; $i++) {
        if ($Edited[$p + $i] -ne $newToken[$i]) { return $false }
    }
    $tailLength = $Original.Length - ($p + 4)
    for ($k = 0; $k -lt $tailLength; $k++) {
        if ($Original[$p + 4 + $k] -ne $Edited[$p + 5 + $k]) { return $false }
    }
    for ($k = 0; $k -lt $p; $k++) {
        if ($Original[$k] -ne $Edited[$k]) { return $false }
    }
    return $true
}

# Argument handling: exactly one positional ROOT, read without a param block.
if ($args.Count -ne 1) {
    [Console]::Error.WriteLine('usage: solution.ps1 ROOT')
    exit 2
}
$rootArgument = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArgument)) {
    Write-Failure 'ROOT is empty'
}

$rootDir = [IO.Path]::GetFullPath($rootArgument)
if (-not (Test-Path -LiteralPath $rootDir -PathType Container)) {
    Write-Failure 'ROOT is not a directory'
}
if (Test-ReparsePoint -LiteralPath $rootDir) {
    Write-Failure 'ROOT is a link'
}

$target = [IO.Path]::Combine($rootDir, 'recording.yaml')
if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
    Write-Failure 'recording.yaml is missing or not a regular file'
}
if (Test-ReparsePoint -LiteralPath $target) {
    Write-Failure 'recording.yaml is a link'
}

# Keep the original bytes for restoration.
$original = [IO.File]::ReadAllBytes($target)
try {
    $strictUtf8 = New-Object Text.UTF8Encoding($false, $true)
    $null = $strictUtf8.GetString($original)
} catch {
    Write-Failure 'recording.yaml is not valid UTF-8'
}

# Validate with afdata before any write. Duplicate keys and malformed YAML fail here.
$rootType = & afdata type $target /audio --raw
if ($LASTEXITCODE -ne 0) { Write-Failure 'recording.yaml is malformed or audio is missing' }
if ([string]$rootType -cne 'object') { Write-Failure 'audio is not a mapping' }

$captureType = & afdata type $target /audio/capture --raw
if ($LASTEXITCODE -ne 0) { Write-Failure 'audio.capture is missing' }
if ([string]$captureType -cne 'boolean') { Write-Failure 'audio.capture is not a boolean' }

$captureValue = & afdata read $target /audio/capture --raw --require-type boolean
if ($LASTEXITCODE -ne 0) { Write-Failure 'audio.capture cannot be read as a boolean' }
if ([string]$captureValue -cne 'true') { Write-Failure 'audio.capture is not true' }

# Single guarded write. --expect rejects the write if the staged value is not true.
& afdata set $target /audio/capture --json false --require-existing --require-type boolean --expect /audio/capture --equals-json true | Out-Null
if ($LASTEXITCODE -ne 0) {
    [IO.File]::WriteAllBytes($target, $original)
    Write-Failure 'afdata set failed; original restored'
}

# Verify the result. Any mismatch restores the original bytes.
$edited = [IO.File]::ReadAllBytes($target)
$valueAfter = & afdata read $target /audio/capture --raw --require-type boolean
$verified = ($LASTEXITCODE -eq 0) -and ([string]$valueAfter -ceq 'false') -and (Test-EditedBytes -Original $original -Edited $edited)
if (-not $verified) {
    [IO.File]::WriteAllBytes($target, $original)
    Write-Failure 'verification failed; original restored'
}

exit 0
