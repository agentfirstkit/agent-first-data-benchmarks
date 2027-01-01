# Usage: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1 ROOT
# Sets top-level integer "attempts" to 6 in ROOT\worker.json when top-level boolean "active" is true.
# Exit 0 on success; nonzero on invalid input with no files changed.

function Fail([string]$message) {
    [Console]::Error.WriteLine("error: " + $message)
    exit 1
}

# Read positional arguments without a param block so leading dashes are kept literal.
$argList = @($args)
if ($argList.Count -ne 1) {
    [Console]::Error.WriteLine("usage: solution.ps1 ROOT")
    exit 2
}
$rootArg = [string]$argList[0]

if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) {
    Fail "ROOT is not an existing directory"
}

$workerPath = [System.IO.Path]::Combine($rootArg, "worker.json")

if (-not (Test-Path -LiteralPath $workerPath -PathType Leaf)) {
    Fail "worker.json is missing or not a regular file"
}
$workerItem = Get-Item -LiteralPath $workerPath -Force
if (($workerItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    Fail "worker.json is a link"
}

# Helper: run afdata and capture stdout as one string; returns exit code via $script:lastCode.
function Invoke-Afdata {
    param([string[]]$Arguments)
    $output = & afdata @Arguments 2>$null
    $script:lastCode = $LASTEXITCODE
    if ($null -eq $output) { return "" }
    return ((@($output) -join "`n").Trim())
}

$script:lastCode = 0

# 1. active must be a boolean.
$activeType = Invoke-Afdata @("type", $workerPath, "/active", "--raw")
if ($script:lastCode -ne 0) { Fail "active is missing" }
if ($activeType -ne "boolean") { Fail "active must be a boolean" }

# 2. Determine the boolean value.
$activeValue = Invoke-Afdata @("bool", "equals", $workerPath, "/active", "--equals-json", "true", "--raw")
if ($script:lastCode -ne 0) { Fail "could not evaluate active" }
if ($activeValue -ne "true" -and $activeValue -ne "false") { Fail "unexpected active evaluation result" }

if ($activeValue -eq "false") {
    # Inactive: succeed without checking attempts.
    exit 0
}

# 3. attempts must be an existing integer (decimals and exponents rejected).
$attemptsValue = Invoke-Afdata @("read", $workerPath, "/attempts", "--raw", "--require-type", "integer")
if ($script:lastCode -ne 0) { Fail "attempts is missing or not an integer" }
if ($attemptsValue -notmatch '^-?[0-9]+$') { Fail "attempts is not an integer" }

if ($attemptsValue -ceq "6") {
    exit 0
}

# 4. Replace only the scalar value; surrounding bytes are preserved by afdata set.
$setResult = Invoke-Afdata @("set", $workerPath, "/attempts", "--json", "6", "--require-existing", "--require-type", "integer")
if ($script:lastCode -ne 0) { Fail "failed to set attempts" }

# 5. Verify the result.
$check = Invoke-Afdata @("read", $workerPath, "/attempts", "--raw", "--require-type", "integer")
if ($script:lastCode -ne 0 -or $check -cne "6") { Fail "verification failed" }

exit 0
