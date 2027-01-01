$ErrorActionPreference = 'Stop'

function Fail([string]$Message, [int]$Code) {
    [Console]::Error.WriteLine($Message)
    exit $Code
}

$argv = @($args)
# Windows PowerShell drops a trailing empty argument (NEW may be empty).
# A dropped trailing empty argument leaves a trailing space on the raw command line.
if ($argv.Count -eq 2 -and [Environment]::CommandLine.EndsWith(' ')) { $argv = @($argv[0], $argv[1], '') }
if ($argv.Count -ne 3) { Fail 'usage: solution.ps1 ROOT OLD NEW' 2 }

$rootArg = [string]$argv[0]
$oldText = [string]$argv[1]
$newText = [string]$argv[2]
if ([string]::IsNullOrEmpty($rootArg)) { Fail 'ROOT is empty' 2 }
if ([string]::IsNullOrEmpty($oldText)) { Fail 'OLD is empty' 2 }

$afd = Get-Command -Name afdata -CommandType Application -ErrorAction SilentlyContinue
if ($null -eq $afd) { Fail 'afdata not found' 3 }

# ROOT must be an existing real directory (not a link).
$rootItem = $null
try { $rootItem = Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop } catch { Fail 'ROOT not found' 1 }
if (-not $rootItem.PSIsContainer) { Fail 'ROOT is not a directory' 1 }
if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'ROOT is a link' 1 }

# message.txt must be a regular file inside ROOT.
$msgPath = [IO.Path]::Combine($rootItem.FullName, 'message.txt')
$msgItem = $null
try { $msgItem = Get-Item -LiteralPath $msgPath -Force -ErrorAction Stop } catch { Fail 'message.txt not found' 1 }
if ($msgItem.PSIsContainer) { Fail 'message.txt is a directory' 1 }
if (($msgItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'message.txt is a link' 1 }

# Strict UTF-8 validation before any change.
$bytes = [IO.File]::ReadAllBytes($msgPath)
$strict = New-Object System.Text.UTF8Encoding($false, $true)
$text = $null
try { $text = $strict.GetString($bytes) } catch { Fail 'message.txt is not valid UTF-8' 1 }

# Count non-overlapping literal matches.
$matchCount = 0
$pos = 0
while ($true) {
    $idx = $text.IndexOf($oldText, $pos, [StringComparison]::Ordinal)
    if ($idx -lt 0) { break }
    $matchCount++
    $pos = $idx + $oldText.Length
}
if ($matchCount -ne 1) { Fail "expected exactly 1 match, found $matchCount" 1 }

# Pass arbitrary literal text to afdata through environment variables.
$envOld = 'AFD_SOLUTION_OLD_TEXT'
$envNew = 'AFD_SOLUTION_NEW_TEXT'
$savedOld = [Environment]::GetEnvironmentVariable($envOld, 'Process')
$savedNew = [Environment]::GetEnvironmentVariable($envNew, 'Process')
$status = 0
try {
    [Environment]::SetEnvironmentVariable($envOld, $oldText, 'Process')
    [Environment]::SetEnvironmentVariable($envNew, $newText, 'Process')

    & $afd.Source text find $msgPath --text-env $envOld --count 1 --output-to stdout | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'afdata text find check failed' 1 }

    if ($newText.Length -eq 0) {
        & $afd.Source text replace $msgPath --old-env $envOld --new= --count 1 --output-to stdout | Out-Null
    } else {
        & $afd.Source text replace $msgPath --old-env $envOld --new-env $envNew --count 1 --output-to stdout | Out-Null
    }
    if ($LASTEXITCODE -ne 0) { Fail 'afdata text replace failed' 1 }
} catch {
    $status = 1
    [Console]::Error.WriteLine($_.Exception.Message)
} finally {
    [Environment]::SetEnvironmentVariable($envOld, $savedOld, 'Process')
    [Environment]::SetEnvironmentVariable($envNew, $savedNew, 'Process')
}
exit $status
