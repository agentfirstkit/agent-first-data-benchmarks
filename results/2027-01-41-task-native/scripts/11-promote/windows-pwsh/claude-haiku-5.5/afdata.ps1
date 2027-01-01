$ErrorActionPreference = 'Stop'

function Fail([string]$message) {
    [Console]::Error.WriteLine("error: $message")
    exit 1
}

# Positional arguments only: exactly one ROOT is accepted.
if ($args.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
$rootArg = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArg)) { Fail 'ROOT is empty' }

# ROOT must exist as a real directory (not a link).
if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Fail 'ROOT is not a directory' }
$rootItem = Get-Item -LiteralPath $rootArg -Force
if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'ROOT is a link' }
$rootPath = $rootItem.FullName

# ticket.json must be a regular file inside ROOT (not a link).
$ticketPath = [IO.Path]::Combine($rootPath, 'ticket.json')
if (-not (Test-Path -LiteralPath $ticketPath -PathType Leaf)) { Fail 'ticket.json missing or not a regular file' }
$ticketItem = Get-Item -LiteralPath $ticketPath -Force
if (($ticketItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'ticket.json is a link' }

# Validate the document with afdata before any write. Every call is checked immediately.
$docType = afdata type $ticketPath --raw
if ($LASTEXITCODE -ne 0) { Fail 'ticket.json is malformed or has duplicate keys' }
if ([string]$docType -cne 'object') { Fail 'top-level JSON value is not an object' }

afdata bool equals $ticketPath /approved --equals-json true --raw | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'approved must be boolean true' }

afdata bool equals $ticketPath /state --equals-text ready --raw | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'state must equal "ready"' }

$histType = afdata type $ticketPath /history --raw
if ($LASTEXITCODE -ne 0) { Fail 'history is missing' }
if ([string]$histType -cne 'array') { Fail 'history must be an array' }

$hasDraft = afdata bool has $ticketPath /draft --raw
if ($LASTEXITCODE -ne 0) { Fail 'could not inspect draft' }
$draftPresent = ([string]$hasDraft -ceq 'true')

# Single staged write: guards are checked by afdata before publication.
if ($draftPresent) {
    afdata edit $ticketPath --expect /approved --equals-json true --expect /state --equals-text ready --set /state --text active --unset /draft --add /history --text active | Out-Null
} else {
    afdata edit $ticketPath --expect /approved --equals-json true --expect /state --equals-text ready --set /state --text active --add /history --text active | Out-Null
}
if ($LASTEXITCODE -ne 0) { Fail 'update rejected; ticket.json unchanged' }

exit 0
