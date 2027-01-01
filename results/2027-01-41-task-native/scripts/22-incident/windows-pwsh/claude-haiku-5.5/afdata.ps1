$ErrorActionPreference = 'Stop'

function Fail([string]$message) {
    [Console]::Error.WriteLine("error: $message")
    exit 1
}

# Runs afdata with the given arguments. Returns stdout text; exits 1 on failure.
function Invoke-Af([string[]]$argv) {
    $out = & afdata @argv
    $code = $LASTEXITCODE
    if ($code -ne 0) { Fail ("afdata failed (exit $code): " + ($argv -join ' ')) }
    return [string]::Join("`n", @($out))
}

# Reads a required boolean at a top-level pointer; returns $true or $false.
function Read-Bool([string]$file, [string]$pointer) {
    $text = Invoke-Af @('read', $file, $pointer, '--require-type', 'boolean', '--raw')
    if ($text -eq 'true') { return $true }
    if ($text -eq 'false') { return $false }
    Fail "non-boolean value at $pointer in $file"
}

if ($args.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
$rootArg = [string]$args[0]
if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Fail 'ROOT is not a directory' }
$root = (Resolve-Path -LiteralPath $rootArg).ProviderPath

$ticket = Join-Path $root 'ticket.json'
$signals = Join-Path $root 'signals.json'
$east = Join-Path $root 'east.json'
$west = Join-Path $root 'west.json'

if (-not (Test-Path -LiteralPath $ticket -PathType Leaf)) { Fail 'missing ticket.json' }
if (-not (Test-Path -LiteralPath $signals -PathType Leaf)) { Fail 'missing signals.json' }

# Ticket phase
$phase = Invoke-Af @('read', $ticket, '/phase', '--require-type', 'string', '--raw', '--to', 'text')
if ($phase -ceq 'closed') { exit 0 }
if (($phase -cne 'open') -and ($phase -cne 'paged')) { Fail "unsupported phase: $phase" }

# Signals
$critical = Read-Bool $signals '/critical'
$muted = Read-Bool $signals '/muted'

if ($muted) {
    $target = 'open'
}
elseif ($critical) {
    $target = 'paged'
}
else {
    foreach ($f in @($east, $west)) {
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { Fail "missing $(Split-Path -Leaf $f)" }
    }
    $eastDown = Read-Bool $east '/down'
    $westDown = Read-Bool $west '/down'
    if ($eastDown -and $westDown) { $target = 'paged' } else { $target = 'open' }
}

if ($phase -ceq $target) { exit 0 }

if ($phase -ceq 'paged' -and $target -ceq 'open') {
    $ack = Read-Bool $ticket '/acknowledged'
    if (-not $ack) { Fail 'paged to open requires acknowledged true' }
}

# Byte-preserving replacement of the phase value only (set keeps surrounding bytes).
$null = Invoke-Af @('set', $ticket, '/phase', '--text', $target, '--require-type', 'string', '--expect', '/phase', '--equals-text', $phase)

$check = Invoke-Af @('read', $ticket, '/phase', '--require-type', 'string', '--raw', '--to', 'text')
if ($check -cne $target) { Fail 'phase verification failed' }
exit 0
