$ErrorActionPreference = 'Stop'

# Usage: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1 ROOT
# Changes jobs.test.strategy.matrix.retry in ROOT\build.yaml from integer 2 to integer 3.

$script:origBytes = $null
$script:wrote = $false

function Stop-Edit {
    param([string]$Message)
    [Console]::Error.WriteLine('error: ' + $Message)
    exit 1
}

function Test-BytesEqual {
    param([byte[]]$A, [byte[]]$B)
    if ($A.Length -ne $B.Length) { return $false }
    for ($k = 0; $k -lt $A.Length; $k++) {
        if ($A[$k] -ne $B[$k]) { return $false }
    }
    return $true
}

function Join-Output {
    param($Lines)
    return ((@($Lines) -join "`n").TrimEnd([char]13, [char]10))
}

function Test-ScalarText {
    param([string]$Value)
    if ($Value -match '^[|>&*!]') { return $false }
    if ($Value.StartsWith("'")) {
        return [bool]([regex]::IsMatch($Value, "^'(?:[^']|'')*'(?:[ ]+#.*|[ ]*)$"))
    }
    if ($Value.StartsWith('"')) {
        return [bool]([regex]::IsMatch($Value, '^"(?:[^"\\]|\\.)*"(?:[ ]+#.*|[ ]*)$'))
    }
    $plain = [regex]::Replace($Value, '[ ]+#.*$', '')
    if ($plain.Length -eq 0) { return $false }
    if ([regex]::IsMatch($plain, ': |:$')) { return $false }
    return $true
}

try {
    $argv = @($args)
    if ($argv.Count -ne 1) { Stop-Edit 'expected exactly one argument: ROOT' }
    $rootArg = [string]$argv[0]
    if ([string]::IsNullOrEmpty($rootArg)) { Stop-Edit 'ROOT is empty' }
    if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Stop-Edit 'ROOT is not a directory' }
    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Stop-Edit 'ROOT is a link' }

    $target = [IO.Path]::Combine($rootItem.FullName, 'build.yaml')
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { Stop-Edit 'build.yaml is missing or not a regular file' }
    $fileItem = Get-Item -LiteralPath $target -Force
    if ($fileItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Stop-Edit 'build.yaml is a link' }

    $script:origBytes = [IO.File]::ReadAllBytes($target)
    $strict = New-Object Text.UTF8Encoding($false, $true)
    try {
        $text = $strict.GetString($script:origBytes)
    } catch {
        Stop-Edit 'build.yaml is not valid UTF-8'
    }
    if ([regex]::IsMatch($text, "`r(?!`n)")) { Stop-Edit 'bare CR in build.yaml' }

    # Structural validation of the block mapping (no aliases, anchors, tags,
    # block scalars, duplicate keys, multiline scalars or sequences).
    $lines = $text.Split([char]10)
    $offset = 0
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $stack = New-Object System.Collections.ArrayList
    $lastIndent = -1
    $lastScalar = $false
    $targetPos = -1
    $targetFound = $false
    $keyRx = '^( *)([A-Za-z0-9_][A-Za-z0-9_.\-]*):(?:([ ]+)(.*))?$'
    for ($i = 0; $i -lt $lines.Length; $i++) {
        $raw = [string]$lines[$i]
        $lineStart = $offset
        $offset += $raw.Length + 1
        $bom = 0
        if ($i -eq 0 -and $raw.Length -gt 0 -and [int]$raw[0] -eq 0xFEFF) { $bom = 1 }
        $content = $raw.Substring($bom)
        if ($content.EndsWith([string][char]13)) { $content = $content.Substring(0, $content.Length - 1) }
        if ([regex]::IsMatch($content, '^[ ]*$')) { continue }
        if ([regex]::IsMatch($content, '^[ ]*#')) { continue }

        $m = [regex]::Match($content, $keyRx)
        if (-not $m.Success) { Stop-Edit ('unsupported YAML at line ' + ($i + 1)) }
        $indent = $m.Groups[1].Length
        $key = $m.Groups[2].Value
        if ($lastScalar -and $indent -gt $lastIndent) { Stop-Edit ('multiline scalar at line ' + ($i + 1)) }
        while ($stack.Count -gt 0 -and $stack[$stack.Count - 1].Indent -ge $indent) {
            $stack.RemoveAt($stack.Count - 1)
        }
        if ($indent -eq 0) {
            $parent = ''
        } else {
            if ($stack.Count -eq 0) { Stop-Edit ('bad indentation at line ' + ($i + 1)) }
            $parent = [string]$stack[$stack.Count - 1].Path
        }
        $path = if ($parent -eq '') { $key } else { $parent + '/' + $key }
        if (-not $seen.Add($path)) { Stop-Edit ('duplicate key ' + $path) }

        $rest = $null
        if ($m.Groups[4].Success) { $rest = $m.Groups[4].Value }
        if ($null -eq $rest -or [regex]::IsMatch($rest, '^[ ]*(#.*)?$')) {
            [void]$stack.Add([pscustomobject]@{ Indent = $indent; Path = $path })
            $lastScalar = $false
            if ($path -ceq 'jobs/test/strategy/matrix/retry') { $targetFound = $true }
        } else {
            if (-not (Test-ScalarText $rest)) { Stop-Edit ('unsupported scalar at line ' + ($i + 1)) }
            $lastScalar = $true
            if ($path -ceq 'jobs/test/strategy/matrix/retry') {
                $targetFound = $true
                if ([regex]::IsMatch($rest, '^2(?:[ ]+#.*|[ ]*)$')) {
                    $targetPos = $lineStart + $bom + $m.Groups[1].Length + $key.Length + 1 + $m.Groups[3].Length
                }
            }
        }
        $lastIndent = $indent
    }

    if (-not $targetFound) { Stop-Edit 'jobs.test.strategy.matrix.retry is missing' }
    if ($targetPos -lt 0) { Stop-Edit 'jobs.test.strategy.matrix.retry is not integer 2' }
    if ($text[$targetPos] -ne '2') { Stop-Edit 'internal position mismatch' }

    # afdata checks before any change.
    $ptr = '/jobs/test/strategy/matrix/retry'
    $typeOut = & afdata type $target /jobs --raw
    if ($LASTEXITCODE -ne 0) { Stop-Edit 'afdata could not read build.yaml' }
    if ((Join-Output $typeOut) -cne 'object') { Stop-Edit 'top-level document is not a mapping' }

    $null = & afdata get $target
    if ($LASTEXITCODE -ne 0) { Stop-Edit 'afdata could not parse build.yaml' }

    $valOut = & afdata read $target $ptr --raw --require-type integer
    if ($LASTEXITCODE -ne 0) { Stop-Edit 'retry is not an integer' }
    if ((Join-Output $valOut) -cne '2') { Stop-Edit 'retry is not 2' }

    $eqOut = & afdata bool equals $target $ptr --equals-json 2 --raw
    if ($LASTEXITCODE -ne 0) { Stop-Edit 'afdata equality check failed' }
    if ((Join-Output $eqOut) -cne 'true') { Stop-Edit 'retry is not integer 2' }

    # Guarded write through afdata.
    $script:wrote = $true
    $null = & afdata set $target $ptr --json 3 --require-type integer --expect $ptr --equals-json 2
    $setRc = $LASTEXITCODE

    $newBytes = [IO.File]::ReadAllBytes($target)
    $expText = $text.Substring(0, $targetPos) + '3' + $text.Substring($targetPos + 1)
    $expBytes = (New-Object Text.UTF8Encoding($false)).GetBytes($expText)
    if ($setRc -ne 0 -or -not (Test-BytesEqual $newBytes $expBytes)) {
        [IO.File]::WriteAllBytes($target, $script:origBytes)
        Stop-Edit 'afdata set failed or changed unrelated bytes; original restored'
    }

    $verOut = & afdata bool equals $target $ptr --equals-json 3 --raw
    if ($LASTEXITCODE -ne 0 -or (Join-Output $verOut) -cne 'true') {
        [IO.File]::WriteAllBytes($target, $script:origBytes)
        Stop-Edit 'post-change verification failed; original restored'
    }
    exit 0
} catch {
    if ($script:wrote -and $null -ne $script:origBytes -and $target) {
        try {
            $cur = [IO.File]::ReadAllBytes($target)
            if (-not (Test-BytesEqual $cur $script:origBytes)) { [IO.File]::WriteAllBytes($target, $script:origBytes) }
        } catch { }
    }
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
