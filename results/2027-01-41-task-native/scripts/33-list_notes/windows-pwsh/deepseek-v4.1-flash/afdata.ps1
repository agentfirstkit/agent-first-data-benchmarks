$ErrorActionPreference = 'Stop'

try {
    if ($args.Count -ne 1) {
        throw 'Expected exactly one argument: ROOT'
    }

    $rootArgument = $args[0]
    if ($null -eq $rootArgument -or $rootArgument.Length -eq 0) {
        throw 'ROOT must not be empty'
    }

    $rootPath = [System.IO.Path]::GetFullPath([string]$rootArgument)
    $trimmedRoot = $rootPath.TrimEnd([char[]]@('\', '/'))
    if ($trimmedRoot.Length -gt 0 -and -not $trimmedRoot.EndsWith(':')) {
        $rootPath = $trimmedRoot
    }
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT is not an existing directory'
    }

    $notesPath = [System.IO.Path]::Combine($rootPath, 'notes')
    if (-not [System.IO.Directory]::Exists($notesPath)) {
        throw 'notes is absent or not a directory'
    }

    $indexPath = [System.IO.Path]::Combine($rootPath, 'index.json')
    if ([System.IO.Directory]::Exists($indexPath)) {
        throw 'index.json is a directory'
    }
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}

& afdata file list $notesPath --relative --suffix .md --output-file $indexPath --replace --under $rootPath
$afdataExit = $LASTEXITCODE
if ($afdataExit -ne 0) {
    exit $afdataExit
}

exit 0
