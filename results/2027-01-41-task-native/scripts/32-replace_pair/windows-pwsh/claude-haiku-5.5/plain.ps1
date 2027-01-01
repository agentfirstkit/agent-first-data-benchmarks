$ErrorActionPreference = 'Stop'

function Fail([string]$msg) {
    [Console]::Error.WriteLine("error: $msg")
    exit 1
}

try {
    $argList = @($args)
    if ($argList.Count -ne 3) { Fail 'usage: solution.ps1 ROOT OLD NEW' }

    $rootArg = [string]$argList[0]
    $old = [string]$argList[1]
    $new = [string]$argList[2]

    if ($rootArg.Length -eq 0) { Fail 'ROOT is empty' }
    if ($old.Length -eq 0) { Fail 'OLD is empty' }

    $base = (Get-Location).ProviderPath
    $rootPath = [IO.Path]::GetFullPath([IO.Path]::Combine($base, $rootArg))

    if (-not (Test-Path -LiteralPath $rootPath -PathType Container)) { Fail 'ROOT is not a directory' }
    $rootItem = Get-Item -LiteralPath $rootPath -Force
    if ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail 'ROOT is a link' }

    $target = [IO.Path]::Combine($rootPath, 'notice.txt')
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { Fail 'notice.txt is missing' }
    $fileItem = Get-Item -LiteralPath $target -Force
    if ($fileItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail 'notice.txt is a link' }

    $hay = [IO.File]::ReadAllBytes($target)
    $n = $hay.Length
    for ($k = 0; $k -lt $n; $k++) {
        if ($hay[$k] -eq 0) { Fail 'notice.txt contains NUL' }
    }

    $needle = [Text.Encoding]::UTF8.GetBytes($old)
    $newBytes = [Text.Encoding]::UTF8.GetBytes($new)
    $m = $needle.Length

    $positions = New-Object System.Collections.ArrayList
    $i = 0
    while ($i -le ($n - $m)) {
        $ok = $true
        for ($j = 0; $j -lt $m; $j++) {
            if ($hay[$i + $j] -ne $needle[$j]) { $ok = $false; break }
        }
        if ($ok) {
            [void]$positions.Add($i)
            $i += $m
            if ($positions.Count -gt 2) { break }
        }
        else {
            $i++
        }
    }

    if ($positions.Count -ne 2) { Fail "expected exactly 2 matches, found $($positions.Count)" }

    $out = New-Object IO.MemoryStream
    $prev = 0
    foreach ($p in $positions) {
        $out.Write($hay, $prev, $p - $prev)
        if ($newBytes.Length -gt 0) { $out.Write($newBytes, 0, $newBytes.Length) }
        $prev = $p + $m
    }
    $out.Write($hay, $prev, $n - $prev)

    [IO.File]::WriteAllBytes($target, $out.ToArray())
    $out.Dispose()
    exit 0
}
catch {
    [Console]::Error.WriteLine("error: $($_.Exception.Message)")
    exit 1
}
