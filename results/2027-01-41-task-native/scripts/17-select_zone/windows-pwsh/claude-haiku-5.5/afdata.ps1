$ErrorActionPreference = 'Stop'

function Fail([string]$Message) {
    [Console]::Error.WriteLine("error: $Message")
    exit 1
}

function Invoke-Afdata([string[]]$CmdArgs) {
    $lines = & afdata @CmdArgs 2>$null
    $code = $LASTEXITCODE
    $text = [string]::Join("`n", @($lines))
    return [pscustomobject]@{ Code = $code; Text = $text }
}

function Test-ReparseOrAttr($Item) {
    return (($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Get-RequiredFile([string]$RootDir, [string]$Name) {
    $p = Join-Path -Path $RootDir -ChildPath $Name
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { Fail "missing required file: $Name" }
    $item = Get-Item -LiteralPath $p -Force
    if ($item.PSIsContainer) { Fail "not a regular file: $Name" }
    if (Test-ReparseOrAttr $item) { Fail "link not allowed: $Name" }
    return $item.FullName
}

# ---- argument ----
$argList = @($args)
if ($argList.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
$rootArg = [string]$argList[0]
if ([string]::IsNullOrEmpty($rootArg)) { Fail 'ROOT is empty' }
if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Fail 'ROOT is not a directory' }
$rootItem = Get-Item -LiteralPath $rootArg -Force
if (Test-ReparseOrAttr $rootItem) { Fail 'ROOT must not be a link' }
$root = $rootItem.FullName

# ---- context.json ----
$ctxPath = Get-RequiredFile $root 'context.json'

$typeCheck = Invoke-Afdata @('read', $ctxPath, '/profile', '--require-type', 'string', '--raw')
if ($typeCheck.Code -ne 0) { Fail 'context.json: /profile missing, not a string, or invalid JSON' }

$profile = $null
foreach ($candidate in @('hold', 'home', 'away')) {
    $m = Invoke-Afdata @('bool', 'equals', $ctxPath, '/profile', '--equals-text', $candidate, '--raw')
    if ($m.Code -ne 0) { Fail 'context.json: could not evaluate /profile' }
    if ($m.Text -eq 'true') {
        if ($null -ne $profile) { Fail 'context.json: ambiguous profile' }
        $profile = $candidate
    }
}
if ($null -eq $profile) { Fail 'context.json: unsupported profile' }

if ($profile -eq 'hold') { exit 0 }

$target = if ($profile -eq 'home') { 'local' } else { 'edge' }

# ---- client.json ----
$clientPath = Get-RequiredFile $root 'client.json'

$net = Invoke-Afdata @('read', $clientPath, '/network', '--require-type', 'object', '--raw')
if ($net.Code -ne 0) { Fail 'client.json: /network missing, not an object, or invalid JSON' }

$zone = Invoke-Afdata @('read', $clientPath, '/network/zone', '--require-type', 'string', '--raw')
if ($zone.Code -ne 0) { Fail 'client.json: /network/zone missing or not a string' }

$same = Invoke-Afdata @('bool', 'equals', $clientPath, '/network/zone', '--equals-text', $target, '--raw')
if ($same.Code -ne 0) { Fail 'client.json: could not evaluate /network/zone' }
if ($same.Text -eq 'true') { exit 0 }

$set = Invoke-Afdata @('set', $clientPath, '/network/zone', '--text', $target, '--require-existing', '--require-type', 'string')
if ($set.Code -ne 0) { Fail 'client.json: update failed' }

$verify = Invoke-Afdata @('bool', 'equals', $clientPath, '/network/zone', '--equals-text', $target, '--raw')
if ($verify.Code -ne 0 -or $verify.Text -ne 'true') { Fail 'client.json: verification failed' }

exit 0
