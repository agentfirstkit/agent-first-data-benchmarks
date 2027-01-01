$ErrorActionPreference = 'Stop'

# Positional arguments only: ROOT is the single argument.
if ($args.Count -ne 1) { [Console]::Error.WriteLine('usage: solution.ps1 ROOT'); exit 1 }
$rootArg = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArg)) { [Console]::Error.WriteLine('ROOT is empty'); exit 1 }

if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) {
    [Console]::Error.WriteLine('ROOT is not a directory'); exit 1
}
$rootItem = Get-Item -LiteralPath $rootArg -Force
if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
    [Console]::Error.WriteLine('ROOT is a link'); exit 1
}
$rootPath = $rootItem.FullName

$gatePath = Join-Path -Path $rootPath -ChildPath 'gate.jsonl'
$groupsPath = Join-Path -Path $rootPath -ChildPath 'groups.json'
$routePath = Join-Path -Path $rootPath -ChildPath 'route.json'

foreach ($p in @($gatePath, $groupsPath)) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        [Console]::Error.WriteLine('missing input file: ' + (Split-Path -Leaf $p)); exit 1
    }
    $it = Get-Item -LiteralPath $p -Force
    if (($it.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        [Console]::Error.WriteLine('input is a link: ' + (Split-Path -Leaf $p)); exit 1
    }
}
if (Test-Path -LiteralPath $routePath) {
    $rit = Get-Item -LiteralPath $routePath -Force
    if ($rit.PSIsContainer -or (($rit.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) {
        [Console]::Error.WriteLine('route.json is not a regular file'); exit 1
    }
}

# 1. Gate: structural protocol check, then the terminal ready flag.
& afdata validate $gatePath --contract event-stream --input-format jsonl --output plain | Out-Null
if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine('gate protocol invalid'); exit 1 }

& afdata assert equals $gatePath /ready --equals-json true --result | Out-Null
if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine('gate not ready'); exit 1 }

# 2. Groups: raw JSON array with typed members.
& afdata read $groupsPath --require-type array | Out-Null
if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine('groups.json is not an array'); exit 1 }

# 3. Publish exactly two distinct primary names atomically (checked before publication).
& afdata query $groupsPath --items /members --require /enabled --type boolean --where /enabled --equals-json true --require /primary --type boolean --require /name --type nonempty-string --where /primary --equals-json true --select /name --unique --sort --min-count 2 --max-count 2 --output-file $routePath --replace --under $rootPath --to json | Out-Null
if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine('route selection failed'); exit 1 }

exit 0
