if ($args.Count -ne 1) { exit 1 }
$rootArgument = $args[0]
if (-not ($rootArgument -is [string])) { exit 1 }
if ($rootArgument.Length -eq 0) { exit 1 }

try {
    $rootPath = [System.IO.Path]::GetFullPath($rootArgument)
} catch {
    exit 1
}

$rootItem = $null
try {
    $rootItem = Get-Item -LiteralPath $rootPath -Force -ErrorAction Stop
} catch {
    exit 1
}
if ($null -eq $rootItem) { exit 1 }
if (-not $rootItem.PSIsContainer) { exit 1 }
if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { exit 1 }

$configPath = [System.IO.Path]::Combine($rootPath, 'config.json')
$docsPath = [System.IO.Path]::Combine($rootPath, 'docs')
$documentPath = [System.IO.Path]::Combine($docsPath, 'quick start.md')

$configItem = $null
try {
    $configItem = Get-Item -LiteralPath $configPath -Force -ErrorAction Stop
} catch {
    exit 1
}
if ($null -eq $configItem) { exit 1 }
if ($configItem.PSIsContainer) { exit 1 }
if (($configItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { exit 1 }

$docsItem = $null
try {
    $docsItem = Get-Item -LiteralPath $docsPath -Force -ErrorAction Stop
} catch {
    exit 1
}
if ($null -eq $docsItem) { exit 1 }
if (-not $docsItem.PSIsContainer) { exit 1 }
if (($docsItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { exit 1 }

$documentItem = $null
try {
    $documentItem = Get-Item -LiteralPath $documentPath -Force -ErrorAction Stop
} catch {
    exit 1
}
if ($null -eq $documentItem) { exit 1 }
if ($documentItem.PSIsContainer) { exit 1 }
if (($documentItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { exit 1 }

$modeOutput = & afdata read $configPath /mode --require-type string --raw
$modeExit = $LASTEXITCODE
if ($modeExit -ne 0) { exit 1 }
$modeValues = @($modeOutput)
if ($modeValues.Count -ne 1) { exit 1 }
if ($null -eq $modeValues[0]) { exit 1 }
if (-not ($modeValues[0] -is [string])) { exit 1 }
if (-not ($modeValues[0] -ceq '"local"')) { exit 1 }

$findOutput = & afdata text find $documentPath --text=--color=auto --count 1
$findExit = $LASTEXITCODE
if ($findExit -ne 0) { exit 1 }

$replaceOutput = & afdata text replace $documentPath --old=--color=auto --new=--color=always --count 1
$replaceExit = $LASTEXITCODE
if ($replaceExit -ne 0) { exit 1 }

exit 0
