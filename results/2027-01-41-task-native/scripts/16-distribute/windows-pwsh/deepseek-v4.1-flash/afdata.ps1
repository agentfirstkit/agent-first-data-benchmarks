function Fail {
    exit 1
}

function Test-RegularFile {
    param([string]$Candidate)
    if ([string]::IsNullOrEmpty($Candidate)) { return $false }
    try {
        if (-not [IO.File]::Exists($Candidate)) { return $false }
        $attributes = [IO.File]::GetAttributes($Candidate)
        if (($attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
        if (($attributes -band [IO.FileAttributes]::Directory) -ne 0) { return $false }
        return $true
    } catch {
        return $false
    }
}

function Test-RegularDirectory {
    param([string]$Candidate)
    if ([string]::IsNullOrEmpty($Candidate)) { return $false }
    try {
        if (-not [IO.Directory]::Exists($Candidate)) { return $false }
        $attributes = [IO.File]::GetAttributes($Candidate)
        if (($attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
        if (($attributes -band [IO.FileAttributes]::Directory) -eq 0) { return $false }
        return $true
    } catch {
        return $false
    }
}

function Test-EntryPresent {
    param([string]$Candidate)
    try {
        if ([IO.File]::Exists($Candidate) -or [IO.Directory]::Exists($Candidate)) {
            return $true
        }
        $null = [IO.File]::GetAttributes($Candidate)
        return $true
    } catch [IO.FileNotFoundException] {
        return $false
    } catch [IO.DirectoryNotFoundException] {
        return $false
    } catch {
        return $true
    }
}

function Test-NamePresent {
    param([string]$DirectoryPath, [string]$Name)
    try {
        foreach ($entryPath in [IO.Directory]::EnumerateFileSystemEntries($DirectoryPath)) {
            $entryName = [IO.Path]::GetFileName($entryPath)
            if ([string]::Equals($entryName, $Name, [StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        }
        return $false
    } catch {
        return $true
    }
}

function Convert-NativeText {
    param($Value)
    if ($null -eq $Value) { return '' }
    if ($Value -is [array]) {
        $parts = New-Object System.Collections.Generic.List[string]
        foreach ($part in $Value) {
            $parts.Add([string]$part)
        }
        return [string]::Join("`n", $parts.ToArray())
    }
    return [string]$Value
}

function Remove-CreatedTargets {
    param([string]$RootPath, [string[]]$TargetPaths)
    $cleanupFailed = $false
    foreach ($targetPath in $TargetPaths) {
        $null = & afdata file remove $targetPath --under $RootPath 2>$null
        if ($LASTEXITCODE -ne 0) {
            $cleanupFailed = $true
        }
    }
    if ($cleanupFailed) { Fail }
}

if ($args.Count -ne 1) { Fail }

$rootArgument = [string]$args[0]
if ($rootArgument.Length -eq 0) { Fail }

try {
    if ([IO.Path]::IsPathRooted($rootArgument)) {
        $rootPath = [IO.Path]::GetFullPath($rootArgument)
    } else {
        $currentPath = (Get-Location).ProviderPath
        $rootPath = [IO.Path]::GetFullPath([IO.Path]::Combine($currentPath, $rootArgument))
    }
} catch {
    Fail
}

if (-not (Test-RegularDirectory $rootPath)) { Fail }

$releasePath = [IO.Path]::Combine($rootPath, 'release.json')
$approvalPath = [IO.Path]::Combine($rootPath, 'approval.json')
$bundlePath = [IO.Path]::Combine($rootPath, 'bundle')
$shelfPath = [IO.Path]::Combine($rootPath, 'shelf')

if (-not (Test-RegularFile $releasePath)) { Fail }

$publishOutput = & afdata read $releasePath /publish --require-type boolean --raw 2>$null
if ($LASTEXITCODE -ne 0) { Fail }
$publishText = Convert-NativeText $publishOutput
if ($publishText -ceq 'false') { exit 0 }
if ($publishText -cne 'true') { Fail }

if (-not (Test-RegularFile $approvalPath)) { Fail }

$signedOutput = & afdata read $approvalPath /signed --require-type boolean --raw 2>$null
if ($LASTEXITCODE -ne 0) { Fail }
$signedText = Convert-NativeText $signedOutput
if ($signedText -cne 'true') { Fail }

if (-not (Test-RegularDirectory $bundlePath)) { Fail }
if (-not (Test-RegularDirectory $shelfPath)) { Fail }

$requiredNames = @('cover art.bin', 'index.txt')
$sourcePaths = New-Object System.Collections.Generic.List[string]
$targetPaths = New-Object System.Collections.Generic.List[string]

foreach ($requiredName in $requiredNames) {
    $sourcePath = [IO.Path]::Combine($bundlePath, $requiredName)
    if (-not (Test-RegularFile $sourcePath)) { Fail }

    $null = & afdata file list $bundlePath --raw --relative --name $requiredName --require-count 1 2>$null
    if ($LASTEXITCODE -ne 0) { Fail }

    $targetPath = [IO.Path]::Combine($shelfPath, $requiredName)
    $null = & afdata file list $shelfPath --raw --relative --name $requiredName --require-count 0 2>$null
    if ($LASTEXITCODE -ne 0) { Fail }
    if (Test-EntryPresent $targetPath) { Fail }
    if (Test-NamePresent $shelfPath $requiredName) { Fail }

    $sourcePaths.Add($sourcePath)
    $targetPaths.Add($targetPath)
}

$manifestJson = '["cover art.bin","index.txt"]'
$stageOutput = $manifestJson | & afdata file stage --destination $shelfPath --files - --root $bundlePath --leaf-only --require-count 2 --under $rootPath 2>$null
if ($LASTEXITCODE -ne 0) {
    Remove-CreatedTargets $rootPath $targetPaths.ToArray()
    Fail
}

$verified = $true
for ($index = 0; $index -lt $requiredNames.Count; $index++) {
    $sameOutput = & afdata bool same-bytes $sourcePaths[$index] $targetPaths[$index] --raw 2>$null
    if ($LASTEXITCODE -ne 0) {
        $verified = $false
        break
    }
    $sameText = Convert-NativeText $sameOutput
    if ($sameText -cne 'true') {
        $verified = $false
        break
    }
}

if (-not $verified) {
    Remove-CreatedTargets $rootPath $targetPaths.ToArray()
    Fail
}

exit 0
