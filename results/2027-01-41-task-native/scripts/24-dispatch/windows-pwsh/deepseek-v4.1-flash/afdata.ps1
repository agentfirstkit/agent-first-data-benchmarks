function Test-RegularFile {
    param([string]$FilePath)
    $itemInfo = Get-Item -LiteralPath $FilePath -Force -ErrorAction SilentlyContinue
    if ($null -eq $itemInfo) { return $false }
    if ($itemInfo.PSIsContainer) { return $false }
    if (($itemInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
    return $true
}

function Invoke-AfdataQuiet {
    param([string[]]$CliArguments)
    & afdata @CliArguments *> $null
    return $LASTEXITCODE
}

if ($args.Count -ne 1) { exit 1 }
$rootArg = $args[0]
if ($null -eq $rootArg) { exit 1 }
$rootArgText = [string]$rootArg
if ($rootArgText.Length -eq 0) { exit 1 }

try {
    $rootPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($rootArgText)
} catch {
    exit 1
}
if ([string]::IsNullOrEmpty($rootPath)) { exit 1 }

$rootItem = Get-Item -LiteralPath $rootPath -Force -ErrorAction SilentlyContinue
if ($null -eq $rootItem) { exit 1 }
if (-not $rootItem.PSIsContainer) { exit 1 }
if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { exit 1 }

$gatePath = [System.IO.Path]::Combine($rootPath, 'gate.jsonl')
$groupsPath = [System.IO.Path]::Combine($rootPath, 'groups.json')
$routePath = [System.IO.Path]::Combine($rootPath, 'route.json')

if (-not (Test-RegularFile -FilePath $gatePath)) { exit 1 }
if (-not (Test-RegularFile -FilePath $groupsPath)) { exit 1 }

$routeItem = Get-Item -LiteralPath $routePath -Force -ErrorAction SilentlyContinue
if ($null -ne $routeItem) {
    if ($routeItem.PSIsContainer) { exit 1 }
    if (($routeItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { exit 1 }
}

$gateValidateCode = Invoke-AfdataQuiet -CliArguments @('validate', $gatePath, '--contract', 'event-stream')
if ($gateValidateCode -ne 0) { exit 1 }

$gateAssertCode = Invoke-AfdataQuiet -CliArguments @('assert', 'equals', $gatePath, '/ready', '--equals-json', 'true', '--result')
if ($gateAssertCode -ne 0) { exit 1 }

$schemaText = @'
{"$schema":"https://json-schema.org/draft/2020-12/schema","type":"array","items":{"type":"object","required":["members"],"properties":{"members":{"type":"array","items":{"type":"object","required":["enabled"],"properties":{"enabled":{"type":"boolean"}},"if":{"required":["enabled"],"properties":{"enabled":{"const":true}}},"then":{"required":["primary","name"],"properties":{"primary":{"type":"boolean"},"name":{"type":"string","minLength":1}}}}}}}}
'@

$schemaText | & afdata validate $groupsPath --schema - 1>$null 2>$null
$groupsSchemaCode = $LASTEXITCODE
if ($groupsSchemaCode -ne 0) { exit 1 }

$queryCode = Invoke-AfdataQuiet -CliArguments @(
    'query', $groupsPath,
    '--items', '/members',
    '--where', '/enabled', '--equals-json', 'true',
    '--where', '/primary', '--equals-json', 'true',
    '--select', '/name',
    '--require-type', 'string',
    '--nonempty',
    '--unique',
    '--sort',
    '--require-count', '2',
    '--to', 'json',
    '--output-file', $routePath,
    '--replace',
    '--under', $rootPath
)
if ($queryCode -ne 0) { exit 1 }

exit 0
