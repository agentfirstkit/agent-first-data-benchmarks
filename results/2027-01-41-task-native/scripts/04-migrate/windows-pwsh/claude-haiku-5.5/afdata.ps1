# Migrate one command example in ROOT\docs\quick start.md from --color=auto to --color=always.
# Usage: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1 ROOT
$ErrorActionPreference = 'Continue'

function Fail([string]$Message) {
    [Console]::Error.WriteLine("error: $Message")
    exit 1
}

function Test-PlainFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.PSIsContainer) { return $false }
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
    return $true
}

function Test-PlainDir([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
    return $true
}

function Count-Occurrences([string]$Haystack, [string]$Needle) {
    $count = 0
    $pos = $Haystack.IndexOf($Needle, [StringComparison]::Ordinal)
    while ($pos -ge 0) {
        $count++
        $pos = $Haystack.IndexOf($Needle, $pos + $Needle.Length, [StringComparison]::Ordinal)
    }
    return $count
}

# ---- Arguments (no param block: read $args verbatim) ----
$argList = @($args)
if ($argList.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
$rootArg = [string]$argList[0]
if ([string]::IsNullOrEmpty($rootArg)) { Fail 'ROOT must not be empty' }
if (-not (Test-PlainDir $rootArg)) { Fail 'ROOT is not a plain directory' }
$root = (Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop).FullName

# ---- Locate inputs ----
$configPath = Join-Path -Path $root -ChildPath 'config.json'
$docsPath = Join-Path -Path $root -ChildPath 'docs'
$docPath = Join-Path -Path $docsPath -ChildPath 'quick start.md'
if (-not (Test-PlainFile $configPath)) { Fail 'missing or non-regular config.json' }
if (-not (Test-PlainDir $docsPath)) { Fail 'missing or non-regular docs directory' }
if (-not (Test-PlainFile $docPath)) { Fail 'missing or non-regular docs/quick start.md' }

# ---- Validate the document before changing anything ----
$oldBytes = [IO.File]::ReadAllBytes($docPath)
$strictUtf8 = New-Object Text.UTF8Encoding($false, $true)
$oldText = $null
try {
    $oldText = $strictUtf8.GetString($oldBytes)
} catch {
    Fail 'docs/quick start.md is not valid UTF-8'
}

$oldLiteral = '--color=auto'
$newLiteral = '--color=always'
$occurrences = Count-Occurrences $oldText $oldLiteral
if ($occurrences -ne 1) { Fail "expected exactly one $oldLiteral, found $occurrences" }

# ---- Validate config.json: top-level mode must be the string "local" ----
$modeOut = & afdata bool equals $configPath /mode --equals-text local --raw
if ($LASTEXITCODE -ne 0) { Fail 'config.json: malformed JSON, duplicate key, or mode is not a string' }
$modeAnswer = (@($modeOut) -join '')
if ($modeAnswer -ne 'true') { Fail 'config.json: mode is not "local"' }

# ---- Confirm the occurrence with afdata (UTF-8 text tooling) ----
& afdata text find $docPath --text=$oldLiteral --count 1 | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'afdata text find did not confirm exactly one occurrence' }

# ---- Expected result bytes, computed before writing ----
$newText = $oldText.Replace($oldLiteral, $newLiteral)
$expectedBytes = (New-Object Text.UTF8Encoding($false)).GetBytes($newText)

# ---- Perform the replacement with afdata ----
& afdata text replace $docPath --old=$oldLiteral --new=$newLiteral --count 1 | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'afdata text replace failed; file unchanged' }

# ---- Verify bytes; restore the original on any mismatch ----
$afterBytes = [IO.File]::ReadAllBytes($docPath)
$same = ($afterBytes.Length -eq $expectedBytes.Length)
if ($same) {
    for ($i = 0; $i -lt $afterBytes.Length; $i++) {
        if ($afterBytes[$i] -ne $expectedBytes[$i]) { $same = $false; break }
    }
}
if (-not $same) {
    [IO.File]::WriteAllBytes($docPath, $oldBytes)
    Fail 'verification failed; original restored'
}

exit 0
