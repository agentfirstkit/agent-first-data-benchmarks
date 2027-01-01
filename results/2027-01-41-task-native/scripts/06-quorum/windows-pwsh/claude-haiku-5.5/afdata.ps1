$ErrorActionPreference = 'Continue'

function Fail([string]$message) {
    [Console]::Error.WriteLine('error: ' + $message)
    exit 1
}

# Run afdata with literal arguments. Returns exit code and trimmed stdout text.
function Invoke-Tool([string[]]$cliArgs) {
    $lines = & afdata @cliArgs 2>$null
    $code = $LASTEXITCODE
    $text = ((@($lines)) -join "`n").Trim()
    return @{ Code = $code; Text = $text }
}

function Get-Type([string]$file, [string]$pointer) {
    $r = Invoke-Tool @('type', $file, $pointer, '--raw')
    if ($r.Code -ne 0) { Fail ("cannot read type of " + $pointer + " in " + $file) }
    return $r.Text
}

function Get-Raw([string]$file, [string]$pointer) {
    $r = Invoke-Tool @('read', $file, $pointer, '--to', 'text', '--raw')
    if ($r.Code -ne 0) { Fail ("cannot read " + $pointer + " in " + $file) }
    return $r.Text
}

function Get-Bool([string]$file, [string]$pointer) {
    if ((Get-Type $file $pointer) -ne 'boolean') { Fail ($pointer + " in " + $file + " is not a boolean") }
    $value = Get-Raw $file $pointer
    if ($value -eq 'true') { return $true }
    if ($value -eq 'false') { return $false }
    Fail ($pointer + " in " + $file + " has an unexpected boolean value")
}

try {
    $argv = @($args)
    if ($argv.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }

    $rootArg = [string]$argv[0]
    if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Fail 'ROOT is not a directory' }
    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail 'ROOT is a link' }
    $root = $rootItem.FullName

    $files = @{}
    foreach ($name in @('state.json', 'a.json', 'b.json', 'c.json')) {
        $path = [IO.Path]::Combine($root, $name)
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Fail ($name + ' is missing or not a regular file') }
        $item = Get-Item -LiteralPath $path -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { Fail ($name + ' is a link') }
        $files[$name] = $path
    }

    $statePath = $files['state.json']

    # Frozen state: succeed without reading votes or writing.
    if (Get-Bool $statePath '/frozen') { exit 0 }

    # Validate and read all votes before any change.
    $approvals = 0
    $vetoes = 0
    foreach ($voter in @('a.json', 'b.json', 'c.json')) {
        $voteFile = $files[$voter]
        $approve = Get-Bool $voteFile '/approve'
        $veto = Get-Bool $voteFile '/veto'
        if ($approve) { $approvals++ }
        if ($veto) { $vetoes++ }
    }

    if ($vetoes -gt 0) { Fail 'a veto blocks the deployment' }
    if ($approvals -lt 2) { exit 0 }

    # Majority: the channel must already exist as a string.
    if ((Get-Type $statePath '/channel') -ne 'string') { Fail 'channel is missing or not a string' }
    $channel = Get-Raw $statePath '/channel'
    if ($channel -eq 'stable') { exit 0 }

    $set = Invoke-Tool @('set', $statePath, '/channel', '--text', 'stable', '--require-existing', '--require-type', 'string')
    if ($set.Code -ne 0) { Fail 'failed to set channel' }

    if ((Get-Type $statePath '/channel') -ne 'string') { Fail 'channel check failed after write' }
    if ((Get-Raw $statePath '/channel') -ne 'stable') { Fail 'channel check failed after write' }
    exit 0
}
catch {
    Fail ('unexpected failure: ' + $_.Exception.Message)
}
