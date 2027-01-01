$createdTargets = New-Object 'System.Collections.Generic.List[string]'

try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one positional argument: ROOT.'
    }

    $rootArgument = [string]$args[0]
    if ([string]::IsNullOrWhiteSpace($rootArgument)) {
        throw 'ROOT must be a non-empty directory path.'
    }

    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must name an existing directory.'
    }

    $releasePath = [System.IO.Path]::Combine($rootPath, 'release.json')
    if (-not [System.IO.File]::Exists($releasePath)) {
        throw 'ROOT/release.json must be an existing regular file.'
    }

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $releaseBytes = [System.IO.File]::ReadAllBytes($releasePath)
    $releaseText = $strictUtf8.GetString($releaseBytes)
    if ($releaseText.Length -gt 0 -and $releaseText[0] -eq [char]0xFEFF) {
        $releaseText = $releaseText.Substring(1)
    }

    Add-Type -AssemblyName System.Web.Extensions
    $jsonParser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $jsonParser.MaxJsonLength = [int]::MaxValue
    $jsonParser.RecursionLimit = 100
    $releaseObject = $jsonParser.DeserializeObject($releaseText)
    if (-not ($releaseObject -is [System.Collections.IDictionary])) {
        throw 'release.json must contain a top-level JSON object.'
    }

    $publishFound = $false
    $publishValue = $null
    foreach ($releaseEntry in $releaseObject.GetEnumerator()) {
        if ([string]::Equals([string]$releaseEntry.Key, 'publish', [System.StringComparison]::Ordinal)) {
            $publishFound = $true
            $publishValue = $releaseEntry.Value
            break
        }
    }
    if (-not $publishFound -or -not ($publishValue -is [bool])) {
        throw 'release.json must have a top-level boolean property named publish.'
    }
    if (-not $publishValue) {
        exit 0
    }

    $approvalPath = [System.IO.Path]::Combine($rootPath, 'approval.json')
    if (-not [System.IO.File]::Exists($approvalPath)) {
        throw 'ROOT/approval.json must be an existing regular file when publish is true.'
    }

    $approvalBytes = [System.IO.File]::ReadAllBytes($approvalPath)
    $approvalText = $strictUtf8.GetString($approvalBytes)
    if ($approvalText.Length -gt 0 -and $approvalText[0] -eq [char]0xFEFF) {
        $approvalText = $approvalText.Substring(1)
    }
    $approvalObject = $jsonParser.DeserializeObject($approvalText)
    if (-not ($approvalObject -is [System.Collections.IDictionary])) {
        throw 'approval.json must contain a top-level JSON object.'
    }

    $signedFound = $false
    $signedValue = $null
    foreach ($approvalEntry in $approvalObject.GetEnumerator()) {
        if ([string]::Equals([string]$approvalEntry.Key, 'signed', [System.StringComparison]::Ordinal)) {
            $signedFound = $true
            $signedValue = $approvalEntry.Value
            break
        }
    }
    if (-not $signedFound -or -not ($signedValue -is [bool]) -or -not $signedValue) {
        throw 'approval.json must have a top-level boolean property named signed whose value is true.'
    }

    $bundlePath = [System.IO.Path]::Combine($rootPath, 'bundle')
    $shelfPath = [System.IO.Path]::Combine($rootPath, 'shelf')
    if (-not [System.IO.Directory]::Exists($bundlePath)) {
        throw 'ROOT/bundle must be an existing directory.'
    }
    if (-not [System.IO.Directory]::Exists($shelfPath)) {
        throw 'ROOT/shelf must be an existing directory.'
    }

    $sourceCoverPath = [System.IO.Path]::Combine($bundlePath, 'cover art.bin')
    $sourceIndexPath = [System.IO.Path]::Combine($bundlePath, 'index.txt')
    if (-not [System.IO.File]::Exists($sourceCoverPath)) {
        throw 'ROOT/bundle/cover art.bin must be an existing regular file.'
    }
    if (-not [System.IO.File]::Exists($sourceIndexPath)) {
        throw 'ROOT/bundle/index.txt must be an existing regular file.'
    }

    $targetCoverPath = [System.IO.Path]::Combine($shelfPath, 'cover art.bin')
    $targetIndexPath = [System.IO.Path]::Combine($shelfPath, 'index.txt')
    if ([System.IO.File]::Exists($targetCoverPath) -or [System.IO.Directory]::Exists($targetCoverPath)) {
        throw 'ROOT/shelf/cover art.bin already exists.'
    }
    if ([System.IO.File]::Exists($targetIndexPath) -or [System.IO.Directory]::Exists($targetIndexPath)) {
        throw 'ROOT/shelf/index.txt already exists.'
    }

    $coverBytes = [System.IO.File]::ReadAllBytes($sourceCoverPath)
    $indexBytes = [System.IO.File]::ReadAllBytes($sourceIndexPath)

    $coverStream = $null
    try {
        $coverStream = [System.IO.File]::Open($targetCoverPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $createdTargets.Add($targetCoverPath)
        $coverStream.Write($coverBytes, 0, $coverBytes.Length)
        $coverStream.Flush()
    }
    finally {
        if ($null -ne $coverStream) {
            $coverStream.Dispose()
        }
    }

    $indexStream = $null
    try {
        $indexStream = [System.IO.File]::Open($targetIndexPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $createdTargets.Add($targetIndexPath)
        $indexStream.Write($indexBytes, 0, $indexBytes.Length)
        $indexStream.Flush()
    }
    finally {
        if ($null -ne $indexStream) {
            $indexStream.Dispose()
        }
    }

    $verifyCoverBytes = [System.IO.File]::ReadAllBytes($targetCoverPath)
    if ($verifyCoverBytes.Length -ne $coverBytes.Length) {
        throw 'Byte verification failed for shelf/cover art.bin.'
    }
    for ($coverByteIndex = 0; $coverByteIndex -lt $coverBytes.Length; $coverByteIndex++) {
        if ($verifyCoverBytes[$coverByteIndex] -ne $coverBytes[$coverByteIndex]) {
            throw 'Byte verification failed for shelf/cover art.bin.'
        }
    }

    $verifyIndexBytes = [System.IO.File]::ReadAllBytes($targetIndexPath)
    if ($verifyIndexBytes.Length -ne $indexBytes.Length) {
        throw 'Byte verification failed for shelf/index.txt.'
    }
    for ($indexByteIndex = 0; $indexByteIndex -lt $indexBytes.Length; $indexByteIndex++) {
        if ($verifyIndexBytes[$indexByteIndex] -ne $indexBytes[$indexByteIndex]) {
            throw 'Byte verification failed for shelf/index.txt.'
        }
    }
}
catch {
    for ($rollbackIndex = $createdTargets.Count - 1; $rollbackIndex -ge 0; $rollbackIndex--) {
        $rollbackPath = $createdTargets[$rollbackIndex]
        try {
            if ([System.IO.File]::Exists($rollbackPath)) {
                [System.IO.File]::Delete($rollbackPath)
            }
        }
        catch {
            [System.Console]::Error.WriteLine('solution.ps1: rollback failed for a newly created target.')
        }
    }
    [System.Console]::Error.WriteLine('solution.ps1: validation or file operation failed.')
    exit 1
}

exit 0
