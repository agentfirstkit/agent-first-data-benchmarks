# Trusted reference tests only. All tools and outputs stay in the session.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$base = (Get-Location).Path
if ((Split-Path $base -Leaf) -notmatch '^afd-[0-9a-f]{32}$') { throw 'Expected a VM workspace' }
$env:CARGO_HOME = Join-Path $base cargo
$env:CARGO_PROFILE_DEV_DEBUG = '0'
$env:CARGO_NET_OFFLINE = 'true'
$env:PYTHONUTF8 = '1'
$env:PYTHONDONTWRITEBYTECODE = '1'
$env:TEMP = $env:TMP = (New-Item -ItemType Directory -Path "$base\tmp").FullName
$env:PSModuleAnalysisCachePath = "$base\tmp\pscache"
[Console]::Error.WriteLine($PSVersionTable.PSVersion.ToString())
$version = '3.13.9'
& curl.exe -fsSL --retry 2 --max-time 90 "https://api.nuget.org/v3-flatcontainer/python/$version/python.$version.nupkg" -o python.zip
if ($LASTEXITCODE) { exit $LASTEXITCODE }
Expand-Archive -LiteralPath python.zip -DestinationPath py
$python = Join-Path $base 'py\tools\python.exe'
Set-Location src
& cargo.exe build --offline --locked --bin afdata
if ($LASTEXITCODE) { exit $LASTEXITCODE }
$env:AFDATA_BIN = Join-Path $PWD 'target\debug\afdata.exe'
& $python -B benchmarks/scripts/windows_steps.py
if ($LASTEXITCODE) { exit $LASTEXITCODE }
if ($env:AFDATA_SHELL_ONLY -eq '1') { exit 0 }
& $python -B benchmarks/scripts/run.py self-test
if ($LASTEXITCODE) { exit $LASTEXITCODE }
& $python -B benchmarks/scripts/windows_composed.py
if ($LASTEXITCODE) { exit $LASTEXITCODE }
& $python -B benchmarks/scripts/pipelines.py
exit $LASTEXITCODE
