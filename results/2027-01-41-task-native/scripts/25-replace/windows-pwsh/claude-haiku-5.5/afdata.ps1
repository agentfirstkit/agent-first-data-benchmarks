$ErrorActionPreference = 'Stop'

function Fail([string]$message) {
    [Console]::Error.WriteLine("error: $message")
    exit 1
}

function Test-PlainFile($item) {
    return (-not $item.PSIsContainer) -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

# Positional arguments only: ROOT OLD NEW
$argv = @($args)
if ($argv.Count -ne 3) { Fail 'usage: solution.ps1 ROOT OLD NEW' }
$root = [string]$argv[0]
$old = [string]$argv[1]
$new = [string]$argv[2]

if ($old.Length -eq 0) { Fail 'OLD must be nonempty' }

# Validate ROOT is a real directory
$rootItem = $null
try { $rootItem = Get-Item -LiteralPath $root -Force -ErrorAction Stop } catch { Fail 'ROOT does not exist' }
if (-not $rootItem.PSIsContainer -or ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    Fail 'ROOT must be a real directory'
}

# Validate notes.txt is a regular file
$file = [IO.Path]::Combine($rootItem.FullName, 'notes.txt')
$fileItem = $null
try { $fileItem = Get-Item -LiteralPath $file -Force -ErrorAction Stop } catch { Fail 'notes.txt is missing' }
if (-not (Test-PlainFile $fileItem)) { Fail 'notes.txt must be a regular file' }

# Read bytes and validate strict UTF-8
$bytes = [IO.File]::ReadAllBytes($file)
$strict = New-Object System.Text.UTF8Encoding($false, $true)
$text = $null
try { $text = $strict.GetString($bytes) } catch { Fail 'notes.txt is not valid UTF-8' }

# Count occurrences, including overlapping ones, and require exactly one
$occurrences = 0
$pos = 0
while ($true) {
    $idx = $text.IndexOf($old, $pos, [StringComparison]::Ordinal)
    if ($idx -lt 0) { break }
    $occurrences++
    if ($occurrences -gt 1) { break }
    $pos = $idx + 1
}
if ($occurrences -ne 1) { Fail "OLD must occur exactly once (found $occurrences)" }

# Pass literal strings through environment variables (avoids argv quoting issues)
$oldVar = 'AFD_NOTES_OLD_TEXT'
$newVar = 'AFD_NOTES_NEW_TEXT'
Set-Item -Path ("env:" + $oldVar) -Value $old
$newInline = ($new.Length -eq 0)
if (-not $newInline) { Set-Item -Path ("env:" + $newVar) -Value $new }

try {
    # Confirm the afdata match count is exactly one
    $null = & afdata text find $file --text-env $oldVar --count 1 --output-to stdout
    if ($LASTEXITCODE -ne 0) { Fail 'afdata found no single match' }

    if ($newInline) {
        $null = & afdata text replace $file --old-env $oldVar --new= --count 1 --output-to stdout
    } else {
        $null = & afdata text replace $file --old-env $oldVar --new-env $newVar --count 1 --output-to stdout
    }
    $status = $LASTEXITCODE
} finally {
    Remove-Item -Path ("env:" + $oldVar) -ErrorAction SilentlyContinue
    Remove-Item -Path ("env:" + $newVar) -ErrorAction SilentlyContinue
}
if ($status -ne 0) { Fail 'afdata text replace failed' }
exit 0
