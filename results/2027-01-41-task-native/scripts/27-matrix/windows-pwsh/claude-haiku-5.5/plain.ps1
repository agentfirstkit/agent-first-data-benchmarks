Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Fail([string]$Msg) {
    [Console]::Error.WriteLine("error: $Msg")
    exit 1
}

function New-Frame([int]$Indent, [string]$Path) {
    return [pscustomobject]@{
        Indent = $Indent
        Keys   = (New-Object 'System.Collections.Generic.HashSet[string]')
        Path   = $Path
    }
}

try {
    $posArgs = @($args)
    if ($posArgs.Count -ne 1) { Fail 'expected exactly one argument: ROOT' }
    $rootArg = [string]$posArgs[0]
    if ([string]::IsNullOrEmpty($rootArg)) { Fail 'ROOT is empty' }

    try { $rootFull = [System.IO.Path]::GetFullPath($rootArg) } catch { Fail 'invalid ROOT path' }
    if (-not (Test-Path -LiteralPath $rootFull -PathType Container)) { Fail 'ROOT is not a directory' }
    $rootItem = Get-Item -LiteralPath $rootFull -Force
    if (([int]$rootItem.Attributes -band 0x400) -ne 0) { Fail 'ROOT is a link' }

    $target = [System.IO.Path]::Combine($rootFull, 'build.yaml')
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { Fail 'build.yaml missing or not a regular file' }
    $fileItem = Get-Item -LiteralPath $target -Force
    if (([int]$fileItem.Attributes -band 0x400) -ne 0) { Fail 'build.yaml is a link' }

    $bytes = [System.IO.File]::ReadAllBytes($target)
    $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    try { $text = $utf8.GetString($bytes) } catch { Fail 'build.yaml is not valid UTF-8' }

    $bom = ''
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) {
        $bom = [string][char]0xFEFF
        $text = $text.Substring(1)
    }

    if ([regex]::IsMatch($text, '[\x00-\x08\x09\x0B\x0C\x0E-\x1F\x7F]')) { Fail 'control characters or tabs not allowed' }
    if ([regex]::IsMatch($text, "\r(?!\n)")) { Fail 'bare CR not allowed' }

    # Split into lines, keeping each line's terminator.
    $lineBodies = New-Object 'System.Collections.Generic.List[string]'
    $lineTerms = New-Object 'System.Collections.Generic.List[string]'
    $pos = 0
    while ($pos -lt $text.Length) {
        $nl = $text.IndexOf("`n", $pos, [System.StringComparison]::Ordinal)
        if ($nl -lt 0) {
            $lineBodies.Add($text.Substring($pos))
            $lineTerms.Add('')
            break
        }
        $seg = $text.Substring($pos, $nl - $pos)
        $term = "`n"
        if ($seg.EndsWith("`r", [System.StringComparison]::Ordinal)) {
            $seg = $seg.Substring(0, $seg.Length - 1)
            $term = "`r`n"
        }
        $lineBodies.Add($seg)
        $lineTerms.Add($term)
        $pos = $nl + 1
    }

    $plain = '-?[A-Za-z0-9_./+][A-Za-z0-9_./+-]*(?: [A-Za-z0-9_./+-]+)*'
    $scalarRx = '^ +("(?:[^"\\]|\\.)*"|' + "'(?:[^']|'')*'" + '|' + $plain + ')(?: +#.*)?$'

    $stack = New-Object System.Collections.ArrayList
    [void]$stack.Add((New-Frame 0 ''))
    $pendingPath = $null
    $pendingIndent = -1
    $contentCount = 0
    $targetIdx = -1
    $targetValue = $null

    for ($li = 0; $li -lt $lineBodies.Count; $li++) {
        $body = $lineBodies[$li]
        if ([regex]::IsMatch($body, '^ *(#.*)?$')) { continue }
        $contentCount++

        $km = [regex]::Match($body, '^( *)([A-Za-z0-9_][A-Za-z0-9_-]*):(.*)$')
        if (-not $km.Success) { Fail "malformed line $($li + 1)" }
        $ind = $km.Groups[1].Length
        $key = $km.Groups[2].Value
        $rest = $km.Groups[3].Value

        if ($null -ne $pendingPath) {
            if ($ind -gt $pendingIndent) {
                [void]$stack.Add((New-Frame $ind $pendingPath))
            }
            $pendingPath = $null
        }

        while ($stack.Count -gt 1 -and $stack[$stack.Count - 1].Indent -gt $ind) {
            $stack.RemoveAt($stack.Count - 1)
        }
        $top = $stack[$stack.Count - 1]
        if ($top.Indent -ne $ind) { Fail "bad indentation at line $($li + 1)" }
        if (-not $top.Keys.Add($key)) { Fail "duplicate key at line $($li + 1)" }

        if ($top.Path -eq '') { $path = $key } else { $path = $top.Path + '.' + $key }

        if ([regex]::IsMatch($rest, '^ *(#.*)?$')) {
            $pendingPath = $path
            $pendingIndent = $ind
            continue
        }

        $sm = [regex]::Match($rest, $scalarRx)
        if (-not $sm.Success) { Fail "unsupported value at line $($li + 1)" }

        if ($path -ceq 'jobs.test.strategy.matrix.retry') {
            $targetIdx = $li
            $targetValue = $sm.Groups[1].Value
        }
    }

    if ($contentCount -eq 0) { Fail 'build.yaml has no content' }
    if ($targetIdx -lt 0) { Fail 'jobs.test.strategy.matrix.retry not found' }
    if ($targetValue -cne '2') { Fail 'jobs.test.strategy.matrix.retry is not integer 2' }

    $oldBody = $lineBodies[$targetIdx]
    $rm = [regex]::Match($oldBody, '^( *retry: +)2((?: +#.*)?)$')
    if (-not $rm.Success) { Fail 'cannot locate retry value' }
    $lineBodies[$targetIdx] = $rm.Groups[1].Value + '3' + $rm.Groups[2].Value

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append($bom)
    for ($li = 0; $li -lt $lineBodies.Count; $li++) {
        [void]$sb.Append($lineBodies[$li])
        [void]$sb.Append($lineTerms[$li])
    }
    $outEnc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllBytes($target, $outEnc.GetBytes($sb.ToString()))
    exit 0
}
catch {
    Fail 'unexpected error'
}
