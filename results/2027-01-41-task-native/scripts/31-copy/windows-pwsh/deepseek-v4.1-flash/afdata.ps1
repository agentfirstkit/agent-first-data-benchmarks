# Copy listed leaf files from ROOT\src to ROOT\out.
# Usage: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File solution.ps1 ROOT

if ($null -eq $args -or $args.Count -ne 1) {
    [Console]::Error.WriteLine('Expected exactly one ROOT argument.')
    exit 2
}

$rootArg = [string]$args[0]
if ([string]::IsNullOrEmpty($rootArg)) {
    [Console]::Error.WriteLine('ROOT must not be empty.')
    exit 2
}

$rootItem = $null
try {
    $rootItem = Get-Item -LiteralPath $rootArg -Force -ErrorAction Stop
} catch {
    [Console]::Error.WriteLine('ROOT does not exist or is not accessible.')
    exit 2
}

if (-not ($rootItem -is [System.IO.DirectoryInfo])) {
    [Console]::Error.WriteLine('ROOT must be a directory.')
    exit 2
}
if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    [Console]::Error.WriteLine('ROOT must not be a symbolic link.')
    exit 2
}

$rootPath = $rootItem.FullName
$listPath = Join-Path -Path $rootPath -ChildPath 'list.txt'
$srcPath = Join-Path -Path $rootPath -ChildPath 'src'
$outPath = Join-Path -Path $rootPath -ChildPath 'out'

$listItem = $null
try {
    $listItem = Get-Item -LiteralPath $listPath -Force -ErrorAction Stop
} catch {
    [Console]::Error.WriteLine('list.txt is missing or inaccessible.')
    exit 2
}
if (-not ($listItem -is [System.IO.FileInfo])) {
    [Console]::Error.WriteLine('list.txt must be a regular file.')
    exit 2
}
if (($listItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    [Console]::Error.WriteLine('list.txt must not be a symbolic link.')
    exit 2
}

$srcItem = $null
try {
    $srcItem = Get-Item -LiteralPath $srcPath -Force -ErrorAction Stop
} catch {
    [Console]::Error.WriteLine('src directory is missing or inaccessible.')
    exit 2
}
if (-not ($srcItem -is [System.IO.DirectoryInfo])) {
    [Console]::Error.WriteLine('src must be a directory.')
    exit 2
}
if (($srcItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    [Console]::Error.WriteLine('src must not be a symbolic link.')
    exit 2
}

$outItem = $null
try {
    $outItem = Get-Item -LiteralPath $outPath -Force -ErrorAction Stop
} catch {
    [Console]::Error.WriteLine('out directory is missing or inaccessible.')
    exit 2
}
if (-not ($outItem -is [System.IO.DirectoryInfo])) {
    [Console]::Error.WriteLine('out must be a directory.')
    exit 2
}
if (($outItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    [Console]::Error.WriteLine('out must not be a symbolic link.')
    exit 2
}

$hasUtf8Bom = $false
$probeStream = $null
try {
    $probeStream = [System.IO.File]::Open($listPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    $probeBytes = New-Object byte[] 3
    $probeCount = $probeStream.Read($probeBytes, 0, 3)
    if ($probeCount -eq 3 -and $probeBytes[0] -eq 0xEF -and $probeBytes[1] -eq 0xBB -and $probeBytes[2] -eq 0xBF) {
        $hasUtf8Bom = $true
    }
} catch {
    [Console]::Error.WriteLine('Unable to read list.txt.')
    exit 2
} finally {
    if ($null -ne $probeStream) {
        $probeStream.Dispose()
    }
}

if (-not $hasUtf8Bom) {
    $stageArgs = @(
        'file',
        'stage',
        "--destination=$outPath",
        "--root=$srcPath",
        "--from-lines=$listPath",
        '--leaf-only',
        '--skip-empty',
        '--max-input-bytes=1099511627776'
    )

    & afdata @stageArgs
    $stageExitCode = $LASTEXITCODE
    if ($stageExitCode -ne 0) {
        exit $stageExitCode
    }
    exit 0
}

$afdataCommand = $null
try {
    $afdataCommand = Get-Command -Name 'afdata' -CommandType Application -ErrorAction Stop | Select-Object -First 1
} catch {
    [Console]::Error.WriteLine('afdata is unavailable.')
    exit 2
}
if ($null -eq $afdataCommand -or [string]::IsNullOrEmpty([string]$afdataCommand.Source)) {
    [Console]::Error.WriteLine('afdata is unavailable.')
    exit 2
}

$lineArgs = @(
    'text',
    'lines',
    '--max-input-bytes=1099511627776',
    $listPath
)
$quotedLineArgs = foreach ($argPart in $lineArgs) {
    if ($argPart -match '[\s"]') {
        '"' + ($argPart -replace '"', '\"') + '"'
    } else {
        $argPart
    }
}

$lineProcess = $null
try {
    $lineStartInfo = New-Object System.Diagnostics.ProcessStartInfo
    $lineStartInfo.FileName = [string]$afdataCommand.Source
    $lineStartInfo.Arguments = ($quotedLineArgs -join ' ')
    $lineStartInfo.UseShellExecute = $false
    $lineStartInfo.RedirectStandardInput = $true
    $lineStartInfo.RedirectStandardOutput = $true
    $lineStartInfo.RedirectStandardError = $false
    $lineProcess = [System.Diagnostics.Process]::Start($lineStartInfo)
    $lineProcess.StandardInput.Close()

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $lineReader = New-Object System.IO.StreamReader($lineProcess.StandardOutput.BaseStream, $utf8NoBom, $false)
    $lineJson = $lineReader.ReadToEnd()
    $lineReader.Dispose()
    $lineProcess.WaitForExit()
} catch {
    if ($null -ne $lineProcess -and -not $lineProcess.HasExited) {
        try { $lineProcess.Kill() } catch { }
    }
    [Console]::Error.WriteLine('Unable to read list.txt.')
    exit 2
}

$lineExitCode = $lineProcess.ExitCode
if ($lineExitCode -ne 0) {
    exit $lineExitCode
}

$lineEvent = $lineJson | ConvertFrom-Json
$rawLines = @($lineEvent.result.value)
$manifestPaths = New-Object System.Collections.ArrayList
for ($lineIndex = 0; $lineIndex -lt $rawLines.Count; $lineIndex++) {
    $lineText = [string]$rawLines[$lineIndex]
    if ($lineIndex -eq 0 -and $lineText.Length -gt 0 -and [int][char]$lineText[0] -eq 0xFEFF) {
        $lineText = $lineText.Substring(1)
    }
    if ($lineText.Length -ne 0) {
        [void]$manifestPaths.Add($lineText)
    }
}

$manifestJson = ConvertTo-Json -InputObject ([string[]]$manifestPaths.ToArray()) -Compress

$bomStageArgs = @(
    'file',
    'stage',
    "--destination=$outPath",
    "--root=$srcPath",
    '--files',
    '-',
    '--leaf-only',
    '--max-input-bytes=1099511627776'
)
$quotedStageArgs = foreach ($argPart in $bomStageArgs) {
    if ($argPart -match '[\s"]') {
        '"' + ($argPart -replace '"', '\"') + '"'
    } else {
        $argPart
    }
}

$stageProcess = $null
try {
    $stageStartInfo = New-Object System.Diagnostics.ProcessStartInfo
    $stageStartInfo.FileName = [string]$afdataCommand.Source
    $stageStartInfo.Arguments = ($quotedStageArgs -join ' ')
    $stageStartInfo.UseShellExecute = $false
    $stageStartInfo.RedirectStandardInput = $true
    $stageStartInfo.RedirectStandardOutput = $false
    $stageStartInfo.RedirectStandardError = $false
    $stageProcess = [System.Diagnostics.Process]::Start($stageStartInfo)

    $manifestBytes = [System.Text.Encoding]::UTF8.GetBytes($manifestJson)
    $stdinStream = $stageProcess.StandardInput.BaseStream
    $stdinStream.Write($manifestBytes, 0, $manifestBytes.Length)
    $stdinStream.Flush()
    $stageProcess.StandardInput.Close()
    $stageProcess.WaitForExit()
} catch {
    if ($null -ne $stageProcess -and -not $stageProcess.HasExited) {
        try { $stageProcess.Kill() } catch { }
    }
    [Console]::Error.WriteLine('Unable to process list.txt.')
    exit 2
}

$bomStageExitCode = $stageProcess.ExitCode
if ($bomStageExitCode -ne 0) {
    exit $bomStageExitCode
}

exit 0
