$ErrorActionPreference = 'Stop'

function Fail-Run {
    param([int]$Code, [string]$Message)
    [Console]::Error.WriteLine($Message)
    exit $Code
}

try {
    $cli = @($args)
    if ($cli.Count -ne 3) {
        Fail-Run 2 'usage: solution.ps1 ROOT OLD NEW'
    }
    $rootArg = [string]$cli[0]
    $oldText = [string]$cli[1]
    $newText = [string]$cli[2]

    if ($oldText.Length -eq 0) {
        Fail-Run 2 'OLD must be nonempty'
    }
    if ($rootArg.Length -eq 0) {
        Fail-Run 2 'ROOT must be nonempty'
    }

    $rootItem = Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop
    if (-not $rootItem.PSIsContainer) {
        Fail-Run 2 'ROOT is not a directory'
    }
    if (([int]$rootItem.Attributes -band [int][IO.FileAttributes]::ReparsePoint) -ne 0) {
        Fail-Run 2 'ROOT is a link'
    }

    $filePath = [IO.Path]::Combine($rootItem.FullName, 'message.txt')
    if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        Fail-Run 2 'message.txt is missing or not a regular file'
    }
    $fileItem = Get-Item -LiteralPath $filePath -Force -ErrorAction Stop
    if ($fileItem.PSIsContainer) {
        Fail-Run 2 'message.txt is not a regular file'
    }
    if (([int]$fileItem.Attributes -band [int][IO.FileAttributes]::ReparsePoint) -ne 0) {
        Fail-Run 2 'message.txt is a link'
    }

    $bytes = [IO.File]::ReadAllBytes($filePath)

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    try {
        $text = $strictUtf8.GetString($bytes)
    }
    catch {
        Fail-Run 3 'message.txt is not valid UTF-8'
    }

    $matchCount = 0
    $firstIndex = -1
    $pos = 0
    while ($true) {
        $idx = $text.IndexOf($oldText, $pos, [StringComparison]::Ordinal)
        if ($idx -lt 0) { break }
        if ($matchCount -eq 0) { $firstIndex = $idx }
        $matchCount++
        $pos = $idx + $oldText.Length
    }

    if ($matchCount -ne 1) {
        Fail-Run 4 ('expected exactly one match, found ' + $matchCount)
    }

    $newContent = $text.Substring(0, $firstIndex) + $newText + $text.Substring($firstIndex + $oldText.Length)
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false, $true)
    $outBytes = $utf8NoBom.GetBytes($newContent)

    [IO.File]::WriteAllBytes($filePath, $outBytes)
    exit 0
}
catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
