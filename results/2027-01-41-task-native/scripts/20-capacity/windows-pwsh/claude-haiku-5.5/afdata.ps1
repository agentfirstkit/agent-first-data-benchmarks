$ErrorActionPreference = 'Stop'

function Fail([string]$message) {
    [Console]::Error.WriteLine($message)
    exit 1
}

function Get-SafeFile([string]$root, [string]$name) {
    $path = [IO.Path]::Combine($root, $name)
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Fail ("missing or non-regular file: " + $name)
    }
    $item = Get-Item -LiteralPath $path -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        Fail ("link not allowed: " + $name)
    }
    return $item.FullName
}

# Exactly one positional argument: ROOT
$cliArgs = @($args)
if ($cliArgs.Count -ne 1) {
    Fail 'usage: solution.ps1 ROOT'
}
$rootArg = [string]$cliArgs[0]
if ([string]::IsNullOrEmpty($rootArg)) {
    Fail 'ROOT is empty'
}
if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) {
    Fail 'ROOT is not a directory'
}
$rootItem = Get-Item -LiteralPath $rootArg -Force
if ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    Fail 'ROOT is a link'
}
$root = $rootItem.FullName

# Read queue.json state (string) and validate it before any change
$queuePath = Get-SafeFile $root 'queue.json'
$stateOut = & afdata read $queuePath '/state' --raw --require-type string
if ($LASTEXITCODE -ne 0) {
    Fail 'queue.json: state missing, malformed or not a string'
}
$stateJson = ($stateOut -join "`n").Trim()
$oldState = $null
try {
    $oldState = $stateJson | ConvertFrom-Json
} catch {
    Fail 'queue.json: state value is malformed'
}
if (-not ($oldState -is [string])) {
    Fail 'queue.json: state is not a string'
}

if ($oldState -ceq 'closed') {
    exit 0
}
if (-not (($oldState -ceq 'open') -or ($oldState -ceq 'full'))) {
    Fail 'queue.json: state must be open, full or closed'
}

# Read loads.json integers
$loadsPath = Get-SafeFile $root 'loads.json'

function Read-LoadInt([string]$name) {
    $out = & afdata read $loadsPath ('/' + $name) --raw --require-type integer
    if ($LASTEXITCODE -ne 0) {
        Fail ("loads.json: " + $name + " missing or not an integer")
    }
    $text = ($out -join "`n").Trim()
    if ($text -cnotmatch '^(0|[1-9][0-9]*)$') {
        Fail ("loads.json: " + $name + " is not a plain integer")
    }
    $value = [int]$text
    if ($value -lt 0 -or $value -gt 9999) {
        Fail ("loads.json: " + $name + " out of range 0..9999")
    }
    return $value
}

$leftValue = Read-LoadInt 'left'
$rightValue = Read-LoadInt 'right'
$limitValue = Read-LoadInt 'limit'

if (($leftValue + $rightValue) -ge $limitValue) {
    $newState = 'full'
} else {
    $newState = 'open'
}

# Update only when the state changes; check the old state at write time
if ($newState -cne $oldState) {
    $setOut = & afdata set $queuePath '/state' --text $newState --require-existing --require-type string --expect '/state' --equals-text $oldState
    if ($LASTEXITCODE -ne 0) {
        Fail 'queue.json: update failed'
    }
}

exit 0
