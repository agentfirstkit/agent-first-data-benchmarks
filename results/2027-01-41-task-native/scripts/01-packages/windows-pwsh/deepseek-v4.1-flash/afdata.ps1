$ErrorActionPreference = 'Stop'

try {
    if ($args.Count -ne 1) { exit 1 }
    $rootArg = [string]$args[0]
    if ([string]::IsNullOrEmpty($rootArg)) { exit 1 }

    $cwdPath = (Get-Location).ProviderPath
    if ([IO.Path]::IsPathRooted($rootArg)) {
        $rootPath = [IO.Path]::GetFullPath($rootArg)
    } else {
        $rootPath = [IO.Path]::GetFullPath([IO.Path]::Combine($cwdPath, $rootArg))
    }
    $srcPath = [IO.Path]::Combine($rootPath, 'src')

    $listJson = & afdata file list $srcPath --recursive --name 'pyproject.toml' --raw --to json
    $listStatus = $LASTEXITCODE
    if ($listStatus -ne 0) { exit 1 }

    $listText = [string]::Join("`n", [string[]]@($listJson))
    if ([string]::IsNullOrEmpty($listText)) { exit 1 }
    $parsedPaths = ConvertFrom-Json -InputObject $listText
    if ($null -eq $parsedPaths) {
        $filePaths = @()
    } else {
        $filePaths = @($parsedPaths)
    }

    foreach ($filePath in $filePaths) {
        if (-not ($filePath -is [string])) { exit 1 }

        $readJson = & afdata read ([string]$filePath) '/project/name' --input-format 'toml' --require-source-type 'string' --raw --to 'json' --reveal-secret
        $readStatus = $LASTEXITCODE
        if ($readStatus -ne 0) { exit 1 }

        $readText = [string]::Join("`n", [string[]]@($readJson))
        if ([string]::IsNullOrEmpty($readText)) { exit 1 }
        $decodedName = ConvertFrom-Json -InputObject $readText
        if (-not ($decodedName -is [string])) { exit 1 }
        if ($decodedName.Length -eq 0) { exit 1 }
    }

    $arrayArgs = @('array')
    foreach ($filePath in $filePaths) {
        $arrayArgs += @('--from-document', [string]$filePath, '--at', '/project/name')
    }
    $arrayArgs += @('--raw', '--to', 'json', '--reveal-secret')

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [Console]::OutputEncoding = $utf8NoBom
    $OutputEncoding = $utf8NoBom

    $arrayJson = & afdata @arrayArgs
    $arrayStatus = $LASTEXITCODE
    if ($arrayStatus -ne 0) { exit 1 }
    $arrayText = [string]::Join("`n", [string[]]@($arrayJson))
    if ([string]::IsNullOrEmpty($arrayText)) { exit 1 }

    $outputPath = [IO.Path]::Combine($rootPath, 'names.json')
    $queryArgs = @('query', '-', '--input-format', 'json', '--sort', '--output-file', $outputPath, '--replace')
    $publishJson = $arrayText | & afdata @queryArgs
    $publishStatus = $LASTEXITCODE
    if ($publishStatus -ne 0) { exit 1 }

    exit 0
} catch {
    exit 1
}
