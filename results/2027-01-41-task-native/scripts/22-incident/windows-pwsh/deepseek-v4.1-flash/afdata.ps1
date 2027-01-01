function Invoke-Afdata {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$CliArgs
    )

    $output = & afdata @CliArgs 2>$null
    $status = $LASTEXITCODE
    if ($status -ne 0) {
        exit 1
    }
    if ($null -eq $output) {
        return ''
    }
    return [string]::Join("`n", [string[]]$output)
}

function Get-RequiredFilePath {
    param(
        [string]$RootPath,
        [string]$FileName
    )

    try {
        $fullPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($RootPath, $FileName))
    } catch {
        exit 1
    }

    if (-not [System.IO.File]::Exists($fullPath)) {
        exit 1
    }

    try {
        $attributes = [System.IO.File]::GetAttributes($fullPath)
    } catch {
        exit 1
    }
    if (($attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
        exit 1
    }
    if (($attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        exit 1
    }

    return $fullPath
}

function Assert-JsonObject {
    param(
        [string]$FilePath
    )

    $kind = Invoke-Afdata @('type', $FilePath, '--raw')
    if ($kind -cne 'object') {
        exit 1
    }
}

function Get-RequiredBoolean {
    param(
        [string]$FilePath,
        [string]$Pointer
    )

    $answer = Invoke-Afdata @('bool', 'equals', $FilePath, $Pointer, '--equals-json', 'true', '--raw')
    if ($answer -ceq 'true') {
        return $true
    }
    if ($answer -ceq 'false') {
        return $false
    }
    exit 1
}

function Test-TextField {
    param(
        [string]$FilePath,
        [string]$Pointer,
        [string]$Expected
    )

    $answer = Invoke-Afdata @('bool', 'equals', $FilePath, $Pointer, '--equals-text', $Expected, '--raw')
    if ($answer -ceq 'true') {
        return $true
    }
    if ($answer -ceq 'false') {
        return $false
    }
    exit 1
}

$ErrorActionPreference = 'Continue'

if ($args.Count -ne 1) {
    exit 1
}

$rootText = [string]$args[0]
if ($rootText.Length -eq 0) {
    exit 1
}

try {
    $basePath = $PWD.ProviderPath
    $rootFull = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($basePath, $rootText))
} catch {
    exit 1
}

if (-not [System.IO.Directory]::Exists($rootFull)) {
    exit 1
}

$ticketFile = Get-RequiredFilePath $rootFull 'ticket.json'
Assert-JsonObject $ticketFile

$isClosed = Test-TextField $ticketFile '/phase' 'closed'
if ($isClosed) {
    exit 0
}

$isOpen = Test-TextField $ticketFile '/phase' 'open'
if ($isOpen) {
    $currentPhase = 'open'
} else {
    $isPaged = Test-TextField $ticketFile '/phase' 'paged'
    if (-not $isPaged) {
        exit 1
    }
    $currentPhase = 'paged'
}

$signalsFile = Get-RequiredFilePath $rootFull 'signals.json'
Assert-JsonObject $signalsFile

$critical = Get-RequiredBoolean $signalsFile '/critical'
$muted = Get-RequiredBoolean $signalsFile '/muted'

if ($muted) {
    $targetPhase = 'open'
} elseif ($critical) {
    $targetPhase = 'paged'
} else {
    $eastFile = Get-RequiredFilePath $rootFull 'east.json'
    Assert-JsonObject $eastFile
    $eastDown = Get-RequiredBoolean $eastFile '/down'

    $westFile = Get-RequiredFilePath $rootFull 'west.json'
    Assert-JsonObject $westFile
    $westDown = Get-RequiredBoolean $westFile '/down'

    if ($eastDown -and $westDown) {
        $targetPhase = 'paged'
    } else {
        $targetPhase = 'open'
    }
}

if ($targetPhase -ceq $currentPhase) {
    exit 0
}

if ($currentPhase -ceq 'paged' -and $targetPhase -ceq 'open') {
    $acknowledged = Get-RequiredBoolean $ticketFile '/acknowledged'
    if (-not $acknowledged) {
        exit 1
    }
}

$setOutput = Invoke-Afdata @('set', $ticketFile, '/phase', '--text', $targetPhase)
try {
    $setEvent = $setOutput | ConvertFrom-Json
} catch {
    exit 1
}
if ($setEvent.kind -ne 'result') {
    exit 1
}
if ($setEvent.result.changed -ne $true) {
    exit 1
}

exit 0
