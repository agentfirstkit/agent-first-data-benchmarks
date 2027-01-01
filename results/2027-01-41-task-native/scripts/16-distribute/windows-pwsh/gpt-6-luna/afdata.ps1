$ErrorActionPreference = 'Continue'

function Test-ByteSequenceEqual {
    param([byte[]]$LeftBytes, [byte[]]$RightBytes)
    if ($LeftBytes.Length -ne $RightBytes.Length) { return $false }
    for ($byteIndex = 0; $byteIndex -lt $LeftBytes.Length; $byteIndex++) {
        if ($LeftBytes[$byteIndex] -ne $RightBytes[$byteIndex]) { return $false }
    }
    return $true
}

$transactionStarted = $false
$rootPath = $null
$coverTarget = $null
$indexTarget = $null

try {
    if ($args.Count -ne 1) { throw 'Expected exactly one ROOT argument.' }
    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) { throw 'ROOT must be an existing directory.' }
    $rootInfo = Get-Item -LiteralPath $rootPath -Force -ErrorAction Stop
    if (($rootInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'ROOT must not be a link.' }

    $releasePath = [System.IO.Path]::Combine($rootPath, 'release.json')
    if (-not [System.IO.File]::Exists($releasePath)) { throw 'release.json must be a regular file.' }
    $releaseInfo = Get-Item -LiteralPath $releasePath -Force -ErrorAction Stop
    if (($releaseInfo.Attributes -band ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::ReparsePoint)) -ne 0) { throw 'release.json must be a regular file.' }

    $publishOutput = & afdata read $releasePath '/publish' --raw --require-type boolean 2>&1
    $publishStatus = $LASTEXITCODE
    if ($publishStatus -ne 0) { throw 'Could not read a boolean release.json publish value.' }
    $publishValue = [string]$publishOutput
    if ($publishValue -ceq 'false') { exit 0 }
    if ($publishValue -cne 'true') { throw 'Invalid release.json publish value.' }

    $approvalPath = [System.IO.Path]::Combine($rootPath, 'approval.json')
    if (-not [System.IO.File]::Exists($approvalPath)) { throw 'approval.json must be a regular file.' }
    $approvalInfo = Get-Item -LiteralPath $approvalPath -Force -ErrorAction Stop
    if (($approvalInfo.Attributes -band ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::ReparsePoint)) -ne 0) { throw 'approval.json must be a regular file.' }
    $signedOutput = & afdata read $approvalPath '/signed' --raw --require-type boolean 2>&1
    $signedStatus = $LASTEXITCODE
    if ($signedStatus -ne 0) { throw 'Could not read a boolean approval.json signed value.' }
    $signedValue = [string]$signedOutput
    if ($signedValue -cne 'true') { throw 'approval.json signed must be true.' }

    $bundlePath = [System.IO.Path]::Combine($rootPath, 'bundle')
    $shelfPath = [System.IO.Path]::Combine($rootPath, 'shelf')
    if (-not [System.IO.Directory]::Exists($bundlePath)) { throw 'bundle must be an existing directory.' }
    if (-not [System.IO.Directory]::Exists($shelfPath)) { throw 'shelf must be an existing directory.' }
    $bundleInfo = Get-Item -LiteralPath $bundlePath -Force -ErrorAction Stop
    $shelfInfo = Get-Item -LiteralPath $shelfPath -Force -ErrorAction Stop
    if (($bundleInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'bundle must not be a link.' }
    if (($shelfInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'shelf must not be a link.' }

    $coverSource = [System.IO.Path]::Combine($bundlePath, 'cover art.bin')
    $indexSource = [System.IO.Path]::Combine($bundlePath, 'index.txt')
    $coverTarget = [System.IO.Path]::Combine($shelfPath, 'cover art.bin')
    $indexTarget = [System.IO.Path]::Combine($shelfPath, 'index.txt')
    foreach ($sourcePath in @($coverSource, $indexSource)) {
        if (-not [System.IO.File]::Exists($sourcePath)) { throw 'Required bundle file is missing or not a regular file.' }
        $sourceInfo = Get-Item -LiteralPath $sourcePath -Force -ErrorAction Stop
        if (($sourceInfo.Attributes -band ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::ReparsePoint)) -ne 0) { throw 'Required bundle file is not a regular file.' }
    }
    foreach ($destinationPath in @($coverTarget, $indexTarget)) {
        if ([System.IO.File]::Exists($destinationPath) -or [System.IO.Directory]::Exists($destinationPath)) { throw 'A target already exists.' }
        $destinationItem = Get-Item -LiteralPath $destinationPath -Force -ErrorAction SilentlyContinue
        if ($null -ne $destinationItem) { throw 'A target already exists.' }
    }

    [byte[]]$coverBytes = [System.IO.File]::ReadAllBytes($coverSource)
    [byte[]]$indexBytes = [System.IO.File]::ReadAllBytes($indexSource)

    $transactionStarted = $true
    $coverCopyOutput = & afdata file copy $coverSource $coverTarget --under $rootPath --verify-content 2>&1
    $coverCopyStatus = $LASTEXITCODE
    if ($coverCopyStatus -ne 0) { throw 'Could not copy cover art.bin.' }
    $indexCopyOutput = & afdata file copy $indexSource $indexTarget --under $rootPath --verify-content 2>&1
    $indexCopyStatus = $LASTEXITCODE
    if ($indexCopyStatus -ne 0) { throw 'Could not copy index.txt.' }

    [byte[]]$coverCopiedBytes = [System.IO.File]::ReadAllBytes($coverTarget)
    [byte[]]$indexCopiedBytes = [System.IO.File]::ReadAllBytes($indexTarget)
    $coverVerifyLimit = [long]$coverBytes.LongLength + [long]$coverCopiedBytes.LongLength
    if ($coverVerifyLimit -lt 1) { $coverVerifyLimit = 1 }
    $coverSameOutput = & afdata bool same-bytes $coverSource $coverTarget --raw --max-input-bytes $coverVerifyLimit 2>&1
    $coverSameStatus = $LASTEXITCODE
    if ($coverSameStatus -ne 0 -or [string]$coverSameOutput -cne 'true') { throw 'cover art.bin byte verification failed.' }
    $indexVerifyLimit = [long]$indexBytes.LongLength + [long]$indexCopiedBytes.LongLength
    if ($indexVerifyLimit -lt 1) { $indexVerifyLimit = 1 }
    $indexSameOutput = & afdata bool same-bytes $indexSource $indexTarget --raw --max-input-bytes $indexVerifyLimit 2>&1
    $indexSameStatus = $LASTEXITCODE
    if ($indexSameStatus -ne 0 -or [string]$indexSameOutput -cne 'true') { throw 'index.txt byte verification failed.' }
    if (-not (Test-ByteSequenceEqual -LeftBytes $coverBytes -RightBytes $coverCopiedBytes)) { throw 'cover art.bin byte verification failed.' }
    if (-not (Test-ByteSequenceEqual -LeftBytes $indexBytes -RightBytes $indexCopiedBytes)) { throw 'index.txt byte verification failed.' }
    exit 0
}
catch {
    $caughtMessage = $_.Exception.Message
    if ($transactionStarted) {
        foreach ($rollbackPath in @($coverTarget, $indexTarget)) {
            if ($null -ne $rollbackPath -and ([System.IO.File]::Exists($rollbackPath) -or [System.IO.Directory]::Exists($rollbackPath))) {
                $removeOutput = & afdata file remove $rollbackPath --under $rootPath 2>&1
                $removeStatus = $LASTEXITCODE
                if ($removeStatus -ne 0) {
                    [Console]::Error.WriteLine('Rollback could not remove a newly created target.')
                }
            }
        }
    }
    [Console]::Error.WriteLine($caughtMessage)
    exit 1
}
