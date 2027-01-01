$ErrorActionPreference = 'Stop'

function Stop-Run([string]$Message) {
    [Console]::Error.WriteLine('error: ' + $Message)
    exit 1
}

function New-Frame([int]$Indent) {
    $map = [System.Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    return @{ Indent = $Indent; Map = $map }
}

function Test-Scalar([string]$v) {
    if ($v.Length -eq 0) { return $false }
    $f = $v[0]
    if ('[{&*!|>%@`'.IndexOf($f) -ge 0) { return $false }
    if ($f -eq '"' -or $f -eq "'") {
        return ($v.Length -ge 2 -and $v[$v.Length - 1] -eq $f)
    }
    if ($v.StartsWith('- ') -or $v -eq '-') { return $false }
    if ($v.IndexOf(': ') -ge 0 -or $v.EndsWith(':')) { return $false }
    return $true
}

try {
    $argv = @($args)
    if ($argv.Count -ne 1) { Stop-Run 'expected exactly one ROOT argument' }
    $rootArg = [string]$argv[0]
    if ($rootArg.Length -eq 0) { Stop-Run 'ROOT is empty' }

    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if (-not $rootItem.PSIsContainer) { Stop-Run 'ROOT is not a directory' }
    if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Stop-Run 'ROOT is a link' }

    $target = [IO.Path]::Combine($rootItem.FullName, 'recording.yaml')
    $fileItem = Get-Item -LiteralPath $target -Force
    if ($fileItem.PSIsContainer) { Stop-Run 'recording.yaml is a directory' }
    if (($fileItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Stop-Run 'recording.yaml is a link' }

    $bytes = [IO.File]::ReadAllBytes($fileItem.FullName)
    $strict = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $strict.GetString($bytes)
    $n = $text.Length
    $cr = [char]13
    $lf = [char]10
    $bomChar = [char]0xFEFF

    # Segment into lines (LF or CRLF; lone CR rejected).
    $lines = New-Object System.Collections.ArrayList
    $lineStart = 0
    $i = 0
    while ($i -lt $n) {
        $c = $text[$i]
        if ($c -eq $cr) {
            if ((($i + 1) -lt $n) -and ($text[$i + 1] -eq $lf)) {
                [void]$lines.Add(@{ Start = $lineStart; End = $i })
                $i += 2
                $lineStart = $i
                continue
            }
            Stop-Run 'lone carriage return is not supported'
        }
        if ($c -eq $lf) {
            [void]$lines.Add(@{ Start = $lineStart; End = $i })
            $i++
            $lineStart = $i
            continue
        }
        $i++
    }
    if ($lineStart -lt $n) { [void]$lines.Add(@{ Start = $lineStart; End = $n }) }
    if (($n -gt 0) -and ($text[0] -eq $bomChar) -and ($lines.Count -gt 0)) {
        $lines[0].Start = 1
    }

    $keyRx = [regex]'^( *)([A-Za-z_][A-Za-z0-9_.\-]*):(?:( +)(.*))?$'
    $rootFrame = New-Frame 0
    $stack = New-Object System.Collections.ArrayList
    [void]$stack.Add($rootFrame)
    $last = $null

    for ($li = 0; $li -lt $lines.Count; $li++) {
        $ln = $lines[$li]
        $lineNo = $li + 1
        $content = $text.Substring($ln.Start, $ln.End - $ln.Start)
        if ($content.Trim([char]32).Length -eq 0) { continue }
        if ($content.TrimStart([char]32).StartsWith('#')) { continue }

        $m = $keyRx.Match($content)
        if (-not $m.Success) { Stop-Run "malformed YAML at line $lineNo" }
        $indent = $m.Groups[1].Length
        $key = $m.Groups[2].Value
        $rest = $null
        if ($m.Groups[4].Success) { $rest = $m.Groups[4].Value }

        $isBlock = $true
        $tokText = $null
        $tokAbs = -1
        $tokLen = 0
        if (($null -ne $rest) -and ($rest.Trim([char]32).Length -gt 0) -and (-not $rest.StartsWith('#'))) {
            $isBlock = $false
            $ci = $rest.IndexOf(' #')
            $valRaw = $rest
            if ($ci -ge 0) { $valRaw = $rest.Substring(0, $ci) }
            $tokText = $valRaw.TrimEnd([char]32)
            if (-not (Test-Scalar $tokText)) { Stop-Run "unsupported or malformed value at line $lineNo" }
            $tokLen = $tokText.Length
            $tokAbs = $ln.Start + $m.Groups[4].Index
        }

        if (($null -ne $last) -and $last.IsBlock -and ($indent -gt $last.Indent)) {
            $child = New-Frame $indent
            $last.Child = $child
            [void]$stack.Add($child)
            $top = $child
        }
        else {
            while (($stack.Count -gt 1) -and ($stack[$stack.Count - 1].Indent -gt $indent)) {
                $stack.RemoveAt($stack.Count - 1)
            }
            $top = $stack[$stack.Count - 1]
            if ($top.Indent -ne $indent) { Stop-Run "bad indentation at line $lineNo" }
        }

        if ($top.Map.ContainsKey($key)) { Stop-Run "duplicate key '$key' at line $lineNo" }
        $entry = @{ Key = $key; Indent = $indent; IsBlock = $isBlock; Child = $null; TokText = $tokText; TokAbs = $tokAbs; TokLen = $tokLen }
        $top.Map.Add($key, $entry)
        $last = $entry
    }

    $rootMap = $rootFrame.Map
    if (-not $rootMap.ContainsKey('audio')) { Stop-Run 'audio is missing' }
    $audio = $rootMap['audio']
    if ((-not $audio.IsBlock) -or ($null -eq $audio.Child)) { Stop-Run 'audio is not a mapping' }
    $am = $audio.Child.Map
    if (-not $am.ContainsKey('capture')) { Stop-Run 'audio.capture is missing' }
    $cap = $am['capture']
    if ($cap.IsBlock) { Stop-Run 'audio.capture is not a scalar' }


    $tok = [string]$cap.TokText
    if ($tok -ceq 'true') { $replacement = 'false' }
    elseif ($tok -ceq 'True') { $replacement = 'False' }
    elseif ($tok -ceq 'TRUE') { $replacement = 'FALSE' }
    else { Stop-Run 'audio.capture is not boolean true' }

    $abs = $cap.TokAbs
    $len = $cap.TokLen
    if ($text.Substring($abs, $len) -cne $cap.TokText) { Stop-Run 'internal offset mismatch' }
    $newText = $text.Substring(0, $abs) + $replacement + $text.Substring($abs + $len)
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $outBytes = $utf8.GetBytes($newText)
    [IO.File]::WriteAllBytes($fileItem.FullName, $outBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
