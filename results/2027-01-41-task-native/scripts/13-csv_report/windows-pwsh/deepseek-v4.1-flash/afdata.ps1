function Fail-Script {
    param([string]$Message)
    [Console]::Error.WriteLine($Message)
    exit 1
}

try {
    if ($args.Count -ne 1) {
        Fail-Script 'Expected exactly one argument: ROOT'
    }

    $rootArg = [string]$args[0]
    if ($rootArg.Length -eq 0) {
        Fail-Script 'ROOT is empty'
    }

    if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) {
        Fail-Script 'ROOT is not an existing directory'
    }

    $rootItem = Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop
    if (-not $rootItem.PSIsContainer) {
        Fail-Script 'ROOT is not a directory'
    }
    if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Fail-Script 'ROOT is not a regular directory'
    }

    $rootFull = $rootItem.FullName
    $pathRoot = [System.IO.Path]::GetPathRoot($rootFull)
    if ($rootFull.Length -gt $pathRoot.Length) {
        $rootFull = $rootFull.TrimEnd([char]'\', [char]'/')
    }

    $jobsPath = [System.IO.Path]::Combine($rootFull, 'jobs.csv')
    $readyPath = [System.IO.Path]::Combine($rootFull, 'ready.json')

    if (-not [System.IO.File]::Exists($jobsPath)) {
        Fail-Script 'jobs.csv is missing or is not a regular file'
    }

    $jobsItem = Get-Item -LiteralPath $jobsPath -Force -ErrorAction Stop
    if ($jobsItem.PSIsContainer) {
        Fail-Script 'jobs.csv is not a regular file'
    }
    if (($jobsItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Fail-Script 'jobs.csv is not a regular file'
    }

    $readyItem = Get-Item -LiteralPath $readyPath -Force -ErrorAction SilentlyContinue
    if ($null -ne $readyItem) {
        if ($readyItem.PSIsContainer) {
            Fail-Script 'ready.json is a directory'
        }
        if (($readyItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            Fail-Script 'ready.json is not a regular file'
        }
    }

    $toolArgs = @(
        'query', $jobsPath,
        '--input-format', 'csv',
        '--require-column', 'id',
        '--require-column', 'state',
        '--require-column', 'title',
        '--where', '/state',
        '--equals-text', 'ready',
        '--field', 'id', '--at', '/id',
        '--field', 'title', '--at', '/title',
        '--output-file', $readyPath,
        '--replace',
        '--under', $rootFull
    )

    $toolOutput = & afdata @toolArgs 2>&1
    $toolStatus = $LASTEXITCODE
    if ($toolStatus -ne 0) {
        foreach ($outputLine in @($toolOutput)) {
            if ($null -ne $outputLine) {
                [Console]::Error.WriteLine([string]$outputLine)
            }
        }
        exit 1
    }

    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
