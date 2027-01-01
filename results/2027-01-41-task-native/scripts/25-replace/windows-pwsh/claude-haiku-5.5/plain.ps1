$ErrorActionPreference = 'Stop'

function Exit-Fail([string]$message) {
    [Console]::Error.WriteLine($message)
    exit 1
}

$argv = @($args)
if ($argv.Count -ne 3) { Exit-Fail 'usage: solution.ps1 ROOT OLD NEW' }

$rootArg = [string]$argv[0]
$oldText = [string]$argv[1]
$newText = [string]$argv[2]

if ($rootArg.Length -eq 0) { Exit-Fail 'ROOT must be nonempty' }
if ($oldText.Length -eq 0) { Exit-Fail 'OLD must be nonempty' }

$strict = New-Object System.Text.UTF8Encoding($false, $true)
try {
    $oldBytes = [byte[]]$strict.GetBytes($oldText)
    $newBytes = [byte[]]$strict.GetBytes($newText)
} catch {
    Exit-Fail 'OLD or NEW is not valid Unicode text'
}

$baseDir = [IO.Directory]::GetCurrentDirectory()
$rootFull = [IO.Path]::GetFullPath([IO.Path]::Combine($baseDir, $rootArg))
if (-not [IO.Directory]::Exists($rootFull)) { Exit-Fail 'ROOT is not a directory' }
$rootInfo = New-Object IO.DirectoryInfo($rootFull)
if (($rootInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Exit-Fail 'ROOT is a link' }

$target = [IO.Path]::Combine($rootFull, 'notes.txt')
$fileInfo = New-Object IO.FileInfo($target)
if (-not $fileInfo.Exists) { Exit-Fail 'notes.txt is missing or not a regular file' }
if (($fileInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Exit-Fail 'notes.txt is a link' }

$bytes = [byte[]][IO.File]::ReadAllBytes($target)
try {
    [void]$strict.GetString($bytes)
} catch {
    Exit-Fail 'notes.txt is not valid UTF-8'
}

# Valid UTF-8 needle in valid UTF-8 haystack: byte matches are character matches.
$oldLen = $oldBytes.Length
$matchCount = 0
$matchPos = -1
for ($i = 0; $i -le ($bytes.Length - $oldLen); $i++) {
    $same = $true
    for ($j = 0; $j -lt $oldLen; $j++) {
        if ($bytes[$i + $j] -ne $oldBytes[$j]) { $same = $false; break }
    }
    if ($same) {
        $matchCount++
        $matchPos = $i
        if ($matchCount -gt 1) { break }
    }
}

if ($matchCount -eq 0) { Exit-Fail 'OLD not found in notes.txt' }
if ($matchCount -gt 1) { Exit-Fail 'OLD occurs more than once in notes.txt' }

$head = [byte[]]$bytes[0..($matchPos - 1)]
if ($matchPos -eq 0) { $head = [byte[]]@() }
$tailStart = $matchPos + $oldLen
if ($tailStart -lt $bytes.Length) {
    $tail = [byte[]]$bytes[$tailStart..($bytes.Length - 1)]
} else {
    $tail = [byte[]]@()
}

$out = New-Object System.Collections.Generic.List[byte]
$out.AddRange([byte[]]$head)
$out.AddRange([byte[]]$newBytes)
$out.AddRange([byte[]]$tail)
$outBytes = $out.ToArray()

try {
    [IO.File]::WriteAllBytes($target, $outBytes)
} catch {
    Exit-Fail 'failed to write notes.txt'
}

exit 0
