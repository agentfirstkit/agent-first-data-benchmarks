$ErrorActionPreference = 'Stop'

function Get-RequiredJsonObject {
    param([string]$JsonPath)

    $documentText = & afdata read $JsonPath --raw --require-type object
    if ($LASTEXITCODE -ne 0) {
        throw 'JSON object validation failed.'
    }
    return $documentText
}

function Get-RequiredJsonBoolean {
    param(
        [string]$JsonPath,
        [string]$JsonPointer
    )

    $booleanText = & afdata read $JsonPath $JsonPointer --raw --to text --require-type boolean
    if ($LASTEXITCODE -ne 0) {
        throw 'JSON boolean validation failed.'
    }
    return [string]$booleanText
}

function Get-RequiredJsonString {
    param(
        [string]$JsonPath,
        [string]$JsonPointer
    )

    $stringText = & afdata read $JsonPath $JsonPointer --raw --to text --require-type string
    if ($LASTEXITCODE -ne 0) {
        throw 'JSON string validation failed.'
    }
    return [string]$stringText
}

function Test-RequiredRegularFile {
    param([string]$LiteralFilePath)

    if (-not (Test-Path -LiteralPath $LiteralFilePath -PathType Leaf)) {
        throw 'Required file is missing or is not a regular file.'
    }
    $fileEntry = Get-Item -LiteralPath $LiteralFilePath -Force
    if ($fileEntry.PSIsContainer) {
        throw 'Required file is not a regular file.'
    }
}

try {
    if ($args.Count -ne 1) {
        throw 'Exactly one ROOT argument is required.'
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArgument)) {
        throw 'ROOT is required.'
    }
    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not (Test-Path -LiteralPath $rootPath -PathType Container)) {
        throw 'ROOT must be an existing directory.'
    }

    $requestPath = [System.IO.Path]::Combine($rootPath, 'request.json')
    Test-RequiredRegularFile $requestPath
    [void](Get-RequiredJsonObject $requestPath)
    $sendText = Get-RequiredJsonBoolean $requestPath '/send'

    if ($sendText -ceq 'false') {
        exit 0
    }
    if ($sendText -cne 'true') {
        throw 'Invalid send value.'
    }

    $laneText = Get-RequiredJsonString $requestPath '/lane'
    if (($laneText -cne 'fast') -and ($laneText -cne 'slow')) {
        throw 'Invalid lane value.'
    }

    if ($laneText -ceq 'fast') {
        $approvalPath = [System.IO.Path]::Combine($rootPath, 'approval.json')
        Test-RequiredRegularFile $approvalPath
        [void](Get-RequiredJsonObject $approvalPath)
        $approvedText = Get-RequiredJsonBoolean $approvalPath '/approved'
        if ($approvedText -cne 'true') {
            throw 'Fast lane is not approved.'
        }
    }

    $selectedDirectory = [System.IO.Path]::Combine($rootPath, $laneText)
    if (-not (Test-Path -LiteralPath $selectedDirectory -PathType Container)) {
        throw 'Selected payload directory is missing.'
    }

    $infoPath = [System.IO.Path]::Combine($selectedDirectory, 'info.json')
    Test-RequiredRegularFile $infoPath
    [void](Get-RequiredJsonObject $infoPath)
    $readyText = Get-RequiredJsonBoolean $infoPath '/ready'
    if ($readyText -cne 'true') {
        throw 'Selected payload is not ready.'
    }

    $outDirectory = [System.IO.Path]::Combine($rootPath, 'out')
    if (-not (Test-Path -LiteralPath $outDirectory -PathType Container)) {
        throw 'Output directory is missing.'
    }

    $payloadSource = [System.IO.Path]::Combine($selectedDirectory, 'payload.bin')
    $receiptSource = [System.IO.Path]::Combine($selectedDirectory, 'receipt.txt')
    Test-RequiredRegularFile $payloadSource
    Test-RequiredRegularFile $receiptSource

    $payloadDestination = [System.IO.Path]::Combine($outDirectory, 'payload.bin')
    $receiptDestination = [System.IO.Path]::Combine($outDirectory, 'receipt.txt')
    if ((Test-Path -LiteralPath $payloadDestination) -or (Test-Path -LiteralPath $receiptDestination)) {
        throw 'An output destination already exists.'
    }

    $copyOutput = & afdata file copy $payloadSource $payloadDestination --verify-content --under $rootPath
    if ($LASTEXITCODE -ne 0) {
        throw 'Payload copy failed.'
    }
    $copyOutput = & afdata file copy $receiptSource $receiptDestination --verify-content --under $rootPath
    if ($LASTEXITCODE -ne 0) {
        throw 'Receipt copy failed.'
    }
} catch {
    [Console]::Error.WriteLine('Invalid handoff input.')
    exit 1
}
