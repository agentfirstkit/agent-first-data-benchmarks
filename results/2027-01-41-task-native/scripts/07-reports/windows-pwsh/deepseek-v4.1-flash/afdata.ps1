$ErrorActionPreference = 'Continue'

if ($args.Count -ne 1) {
    exit 1
}

$rootArg = $args[0]
if ($null -eq $rootArg -or $rootArg.Length -eq 0) {
    exit 1
}

try {
    $rootFull = [System.IO.Path]::GetFullPath($rootArg)
} catch {
    exit 1
}

$inDir = [System.IO.Path]::Combine($rootFull, 'in')
$outFile = [System.IO.Path]::Combine($rootFull, 'result.json')

# Check the input directory and whether a file literally named ".json" exists.
# Such a filename has no extension for afdata's directory scanner, so that case
# is handled through a temporary staging directory below.
$dotOut = & afdata file list $inDir --suffix .json --name .json --raw
if ($LASTEXITCODE -ne 0) {
    exit 1
}
$dotText = ($dotOut | Out-String).Trim()

if ($dotText -eq '[]') {
    $null = & afdata query `
        --directory $inDir `
        --suffix .json `
        --require /id --type nonempty-string `
        --require /ok --type boolean `
        --where /ok --equals-json true `
        --select /id `
        --sort `
        --to json `
        --output-file $outFile `
        --replace `
        --under $rootFull `
        --max-input-bytes 1073741824
    if ($LASTEXITCODE -ne 0) {
        exit 1
    }
    exit 0
}

$tempDir = $null
$exitCode = 1
try {
    $tempRoot = [System.IO.Path]::GetTempPath()
    $tempDir = [System.IO.Path]::Combine($tempRoot, 'afdata-solution-' + [Guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($tempDir)

    $manifest = [System.IO.Path]::Combine($tempDir, 'manifest.tmp')
    $null = & afdata file list $inDir `
        --suffix .json `
        --relative `
        --to json `
        --output-file $manifest
    if ($LASTEXITCODE -ne 0) {
        throw 'list failed'
    }

    $manifestText = [System.IO.File]::ReadAllText($manifest, (New-Object System.Text.UTF8Encoding($false)))
    $parsedNames = ConvertFrom-Json -InputObject $manifestText
    $names = @()
    if ($null -ne $parsedNames) {
        $names = @($parsedNames)
    }

    $index = 0
    foreach ($name in $names) {
        $src = [System.IO.Path]::Combine($inDir, [string]$name)
        $dst = [System.IO.Path]::Combine($tempDir, ('item{0:D8}.json' -f $index))
        $null = & afdata file copy $src $dst --verify-content
        if ($LASTEXITCODE -ne 0) {
            throw 'copy failed'
        }
        $index++
    }

    $null = & afdata query `
        --directory $tempDir `
        --suffix .json `
        --require /id --type nonempty-string `
        --require /ok --type boolean `
        --where /ok --equals-json true `
        --select /id `
        --sort `
        --to json `
        --output-file $outFile `
        --replace `
        --under $rootFull `
        --max-input-bytes 1073741824
    if ($LASTEXITCODE -eq 0) {
        $exitCode = 0
    }
} catch {
    $exitCode = 1
} finally {
    if ($null -ne $tempDir) {
        try {
            if ([System.IO.Directory]::Exists($tempDir)) {
                [System.IO.Directory]::Delete($tempDir, $true)
            }
        } catch {
            $exitCode = 1
        }
    }
}

exit $exitCode
