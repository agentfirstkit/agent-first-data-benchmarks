$ErrorActionPreference = 'Continue'

function Invoke-Afd {
    param([string[]]$AfdArgs)
    $afdStdout = & afdata @AfdArgs 2>$null
    $afdExit = $LASTEXITCODE
    [pscustomobject]@{
        ExitCode = $afdExit
        Stdout   = ($afdStdout -join "`n")
    }
}

try {
    if ($args.Count -ne 1) {
        exit 1
    }

    $rootArg = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArg)) {
        exit 1
    }

    $rootItem = Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop
    if ($rootItem.PSProvider.Name -ne 'FileSystem') {
        exit 1
    }
    if (-not $rootItem.PSIsContainer) {
        exit 1
    }
    if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        exit 1
    }

    $rootFull = $rootItem.FullName
    $ticketPath = [System.IO.Path]::Combine($rootFull, 'ticket.json')

    $ticketItem = Get-Item -LiteralPath $ticketPath -Force -ErrorAction Stop
    if ($ticketItem.PSProvider.Name -ne 'FileSystem') {
        exit 1
    }
    if ($ticketItem.PSIsContainer) {
        exit 1
    }
    if (($ticketItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        exit 1
    }

    $ticketFull = $ticketItem.FullName
    $ticketParent = [System.IO.Path]::GetDirectoryName($ticketFull)
    if ($null -eq $ticketParent) {
        exit 1
    }
    if ($ticketParent.TrimEnd('\') -ine $rootFull.TrimEnd('\')) {
        exit 1
    }
}
catch {
    exit 1
}

$probe = Invoke-Afd @('type', $ticketPath, '--raw')
if ($probe.ExitCode -ne 0 -or $probe.Stdout -cne 'object') {
    exit 1
}

$probe = Invoke-Afd @('type', $ticketPath, '/approved', '--raw')
if ($probe.ExitCode -ne 0 -or $probe.Stdout -cne 'boolean') {
    exit 1
}

$probe = Invoke-Afd @('bool', 'equals', $ticketPath, '/approved', '--equals-json', 'true', '--raw')
if ($probe.ExitCode -ne 0 -or $probe.Stdout -cne 'true') {
    exit 1
}

$probe = Invoke-Afd @('type', $ticketPath, '/state', '--raw')
if ($probe.ExitCode -ne 0 -or $probe.Stdout -cne 'string') {
    exit 1
}

$probe = Invoke-Afd @('bool', 'equals', $ticketPath, '/state', '--equals-text', 'ready', '--raw')
if ($probe.ExitCode -ne 0 -or $probe.Stdout -cne 'true') {
    exit 1
}

$probe = Invoke-Afd @('type', $ticketPath, '/history', '--raw')
if ($probe.ExitCode -ne 0 -or $probe.Stdout -cne 'array') {
    exit 1
}

$probe = Invoke-Afd @('bool', 'has', $ticketPath, '/draft', '--raw')
if ($probe.ExitCode -ne 0) {
    exit 1
}
if ($probe.Stdout -ceq 'true') {
    $hasDraft = $true
}
elseif ($probe.Stdout -ceq 'false') {
    $hasDraft = $false
}
else {
    exit 1
}

$editArgs = @('edit', $ticketPath, '--set', '/state', '--text', 'active')
if ($hasDraft) {
    $editArgs += @('--unset', '/draft')
}
$editArgs += @('--add', '/history', '--text', 'active')

$result = Invoke-Afd $editArgs
if ($result.ExitCode -ne 0) {
    exit 1
}

exit 0
