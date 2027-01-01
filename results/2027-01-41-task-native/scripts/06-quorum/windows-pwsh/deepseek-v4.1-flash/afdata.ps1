if ($args.Count -lt 1) {
    exit 1
}

$rootArgument = [string]$args[0]
if ($rootArgument.Length -eq 0) {
    exit 1
}

$currentDirectory = (Get-Location).ProviderPath
if ([System.IO.Path]::IsPathRooted($rootArgument)) {
    $rootFullPath = [System.IO.Path]::GetFullPath($rootArgument)
}
else {
    $rootFullPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($currentDirectory, $rootArgument))
}

$statePath = [System.IO.Path]::Combine($rootFullPath, 'state.json')
$votePaths = @(
    [System.IO.Path]::Combine($rootFullPath, 'a.json'),
    [System.IO.Path]::Combine($rootFullPath, 'b.json'),
    [System.IO.Path]::Combine($rootFullPath, 'c.json')
)

$frozenOutput = & afdata read $statePath /frozen --require-type boolean --raw 2>$null
$frozenStatus = $LASTEXITCODE
if ($frozenStatus -ne 0) {
    exit 1
}
$frozenText = [string]$frozenOutput
if ($frozenText -ceq 'true') {
    exit 0
}
if ($frozenText -cne 'false') {
    exit 1
}

$approvalCount = 0
$hasVeto = $false

foreach ($votePath in $votePaths) {
    $approveOutput = & afdata read $votePath /approve --require-type boolean --raw 2>$null
    $approveStatus = $LASTEXITCODE
    if ($approveStatus -ne 0) {
        exit 1
    }

    $vetoOutput = & afdata read $votePath /veto --require-type boolean --raw 2>$null
    $vetoStatus = $LASTEXITCODE
    if ($vetoStatus -ne 0) {
        exit 1
    }

    $approveText = [string]$approveOutput
    $vetoText = [string]$vetoOutput

    if ($approveText -ceq 'true') {
        $approvalCount = $approvalCount + 1
    }
    elseif ($approveText -cne 'false') {
        exit 1
    }

    if ($vetoText -ceq 'true') {
        $hasVeto = $true
    }
    elseif ($vetoText -cne 'false') {
        exit 1
    }
}

if ($hasVeto) {
    exit 1
}

if ($approvalCount -lt 2) {
    exit 0
}

$channelOutput = & afdata read $statePath /channel --require-type string --raw 2>$null
$channelStatus = $LASTEXITCODE
if ($channelStatus -ne 0) {
    exit 1
}

$setOutput = & afdata set $statePath /channel --text stable --require-existing --require-type string 2>$null
$setStatus = $LASTEXITCODE
if ($setStatus -ne 0) {
    exit 1
}

exit 0
