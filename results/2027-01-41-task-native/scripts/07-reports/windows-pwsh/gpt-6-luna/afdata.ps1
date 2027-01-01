$ErrorActionPreference = 'Stop'

try {
    if ($args.Count -lt 1) {
        throw 'ROOT positional argument is required.'
    }

    $rootPath = [System.IO.Path]::GetFullPath([string]$args[0])
    if (-not [System.IO.Directory]::Exists($rootPath)) {
        throw 'ROOT must be an existing directory.'
    }

    $inputPath = [System.IO.Path]::Combine($rootPath, 'in')
    if (-not [System.IO.Directory]::Exists($inputPath)) {
        throw 'Input directory ROOT\in is missing.'
    }

    $reportPaths = @([System.IO.Directory]::GetFiles($inputPath, '*', [System.IO.SearchOption]::TopDirectoryOnly) |
        Where-Object { $_.EndsWith('.json', [System.StringComparison]::Ordinal) })

    $ids = New-Object 'System.Collections.Generic.List[string]'
    foreach ($reportPath in $reportPaths) {
        $rootType = & afdata type $reportPath --raw
        if ($LASTEXITCODE -ne 0) {
            throw "Could not read JSON report: $reportPath"
        }
        if ([string]$rootType -cne 'object') {
            throw "Report root must be an object: $reportPath"
        }

        $idJson = & afdata read $reportPath '/id' --raw --require-type string
        if ($LASTEXITCODE -ne 0) {
            throw "Report must have a string id: $reportPath"
        }
        $idValue = ConvertFrom-Json -InputObject ([string]$idJson)
        if (-not ($idValue -is [string]) -or $idValue.Length -eq 0) {
            throw "Report id must be a nonempty string: $reportPath"
        }

        $okJson = & afdata read $reportPath '/ok' --raw --require-type boolean
        if ($LASTEXITCODE -ne 0) {
            throw "Report must have a boolean ok: $reportPath"
        }
        $okValue = ConvertFrom-Json -InputObject ([string]$okJson)
        if (-not ($okValue -is [bool])) {
            throw "Report ok must be a boolean: $reportPath"
        }
        if ($okValue) {
            $ids.Add($idValue)
        }
    }

    $ids.Sort([System.StringComparer]::Ordinal)
    $jsonText = ConvertTo-Json -InputObject ([string[]]$ids.ToArray()) -Compress
    if (-not ($jsonText -is [string])) {
        throw 'Could not serialize result array.'
    }
    $jsonText += "`n"

    $outputPath = [System.IO.Path]::Combine($rootPath, 'result.json')
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($outputPath, $jsonText, $utf8NoBom)
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
