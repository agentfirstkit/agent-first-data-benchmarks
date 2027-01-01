$ErrorActionPreference = 'Stop'

function Fail([string]$msg) {
    [Console]::Error.WriteLine("error: $msg")
    exit 1
}

function Test-Link([string]$path) {
    $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
    return [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

function Test-LeafName([string]$n) {
    if ($n -eq '.' -or $n -eq '..') { return $false }
    if ($n.IndexOfAny([char[]]'/\:*?"<>|') -ge 0) { return $false }
    foreach ($ch in $n.ToCharArray()) {
        if ([int]$ch -lt 0x20 -or [int]$ch -eq 0x7f) { return $false }
    }
    if ($n.EndsWith('.') -or $n.EndsWith(' ')) { return $false }
    return $true
}

$scriptArgs = @($args)

function Main {
    $argList = @($scriptArgs)
    if ($argList.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
    $rootArg = [string]$argList[0]
    if ($rootArg.Length -eq 0) { Fail 'ROOT is empty' }

    $cwd = (Get-Location).ProviderPath
    $root = [IO.Path]::GetFullPath([IO.Path]::Combine($cwd, $rootArg))
    if (-not [IO.Directory]::Exists($root)) { Fail "ROOT is not a directory: $root" }
    if (Test-Link $root) { Fail 'ROOT is a link' }

    $listPath = [IO.Path]::Combine($root, 'list.txt')
    $srcDir = [IO.Path]::Combine($root, 'src')
    $outDir = [IO.Path]::Combine($root, 'out')

    if (-not [IO.File]::Exists($listPath)) { Fail 'missing list.txt' }
    if (Test-Link $listPath) { Fail 'list.txt is a link' }
    if (-not [IO.Directory]::Exists($srcDir)) { Fail 'missing src directory' }
    if (Test-Link $srcDir) { Fail 'src is a link' }
    if (-not [IO.Directory]::Exists($outDir)) { Fail 'missing out directory' }
    if (Test-Link $outDir) { Fail 'out is a link' }

    $bytes = [IO.File]::ReadAllBytes($listPath)
    $enc = New-Object System.Text.UTF8Encoding($false, $true)
    try {
        $text = $enc.GetString($bytes)
    } catch {
        Fail 'list.txt is not valid UTF-8'
    }
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }

    $names = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($raw in $text.Split([char]10)) {
        $line = $raw
        if ($line.EndsWith([string][char]13)) { $line = $line.Substring(0, $line.Length - 1) }
        if ($line.Length -eq 0) { continue }
        if (-not (Test-LeafName $line)) { Fail "invalid file name: [$line]" }
        if (-not $seen.Add($line)) { Fail "duplicate name: [$line]" }
        $names.Add($line)
    }

    # Validate everything before changing anything.
    $pairs = New-Object 'System.Collections.Generic.List[object]'
    foreach ($n in $names) {
        $src = [IO.Path]::Combine($srcDir, $n)
        $dst = [IO.Path]::Combine($outDir, $n)
        if (-not [IO.File]::Exists($src)) { Fail "missing input file: [$n]" }
        if (Test-Link $src) { Fail "input is a link: [$n]" }
        $existing = Get-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue
        if ($null -ne $existing) { Fail "target already exists: [$n]" }
        $pairs.Add(@($src, $dst))
    }

    $done = New-Object 'System.Collections.Generic.List[string]'
    try {
        foreach ($p in $pairs) {
            [IO.File]::Copy([string]$p[0], [string]$p[1], $false)
            $done.Add([string]$p[1])
        }
    } catch {
        foreach ($d in $done) {
            Remove-Item -LiteralPath $d -Force -ErrorAction SilentlyContinue
        }
        Fail "copy failed: $($_.Exception.Message)"
    }
    exit 0
}

try {
    Main
} catch {
    Fail $_.Exception.Message
}
