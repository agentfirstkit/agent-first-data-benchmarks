function ConvertTo-WinArg {
  param([string]$Text)
  if ($null -eq $Text) { $Text = '' }
  $builder = New-Object System.Text.StringBuilder
  [void]$builder.Append('"')
  $backslashCount = 0
  for ($charIndex = 0; $charIndex -lt $Text.Length; $charIndex++) {
    $currentChar = $Text[$charIndex]
    if ($currentChar -eq '\') {
      $backslashCount++
      continue
    }
    if ($currentChar -eq '"') {
      [void]$builder.Append(('\' * ($backslashCount * 2 + 1)))
      [void]$builder.Append('"')
      $backslashCount = 0
      continue
    }
    if ($backslashCount -gt 0) {
      [void]$builder.Append(('\' * $backslashCount))
      $backslashCount = 0
    }
    [void]$builder.Append($currentChar)
  }
  if ($backslashCount -gt 0) {
    [void]$builder.Append(('\' * ($backslashCount * 2)))
  }
  [void]$builder.Append('"')
  return $builder.ToString()
}

function Invoke-AFData {
  param([string[]]$AfTokens)
  $startInfo = New-Object System.Diagnostics.ProcessStartInfo
  $startInfo.FileName = 'afdata'
  $startInfo.UseShellExecute = $false
  $startInfo.RedirectStandardOutput = $true
  $startInfo.RedirectStandardError = $true
  $startInfo.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
  $startInfo.StandardErrorEncoding = New-Object System.Text.UTF8Encoding($false)
  $startInfo.CreateNoWindow = $true

  $quotedTokens = @()
  foreach ($tokenText in $AfTokens) {
    $quotedTokens += (ConvertTo-WinArg -Text $tokenText)
  }
  $startInfo.Arguments = $quotedTokens -join ' '

  $process = New-Object System.Diagnostics.Process
  $process.StartInfo = $startInfo
  try {
    [void]$process.Start()
    $stdOutText = $process.StandardOutput.ReadToEnd()
    $stdErrText = $process.StandardError.ReadToEnd()
    $process.WaitForExit()
    $exitValue = $process.ExitCode
    return @{ ExitCode = $exitValue; StdOut = $stdOutText; StdErr = $stdErrText }
  } catch {
    return @{ ExitCode = -1; StdOut = ''; StdErr = 'Failed to run afdata' }
  } finally {
    [void]$process.Dispose()
  }
}

function Stop-WithError {
  param([string]$Message)
  [Console]::Error.WriteLine($Message)
  exit 1
}

$scriptArgs = $args
if ($null -eq $scriptArgs -or $scriptArgs.Count -ne 2) {
  Stop-WithError 'Usage: solution.ps1 ROOT ID'
}

$rootArg = [string]$scriptArgs[0]
$idArg = [string]$scriptArgs[1]
if ([string]::IsNullOrEmpty($rootArg)) {
  Stop-WithError 'ROOT must be a directory path'
}

$rootFull = $null
try {
  $rootFull = [System.IO.Path]::GetFullPath($rootArg)
} catch {
  Stop-WithError 'ROOT is not a valid directory path'
}
if ([string]::IsNullOrEmpty($rootFull)) {
  Stop-WithError 'ROOT is not a valid directory path'
}

try {
  $rootAttributes = [System.IO.File]::GetAttributes($rootFull)
} catch {
  Stop-WithError 'ROOT does not exist'
}
if (($rootAttributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
  Stop-WithError 'ROOT is not a directory'
}
if (($rootAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
  Stop-WithError 'ROOT must not be a link'
}

$jobsPath = [System.IO.Path]::Combine($rootFull, 'jobs.tsv')
try {
  $jobsAttributes = [System.IO.File]::GetAttributes($jobsPath)
} catch {
  Stop-WithError 'jobs.tsv does not exist'
}
if (($jobsAttributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
  Stop-WithError 'jobs.tsv is not a regular file'
}
if (($jobsAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
  Stop-WithError 'jobs.tsv must not be a link'
}

$equalsTextArg = '--equals-text=' + $idArg
$queryTokens = @(
  'query',
  $jobsPath,
  '--input-format', 'tsv',
  '--require-column', 'id',
  '--require-column', 'state',
  '--where', '/id',
  $equalsTextArg,
  '--require-count', '1',
  '--raw'
)
$queryResult = Invoke-AFData -AfTokens $queryTokens
if ($queryResult.ExitCode -ne 0) {
  $detailText = $queryResult.StdErr.Trim()
  if ([string]::IsNullOrEmpty($detailText)) {
    $detailText = $queryResult.StdOut.Trim()
  }
  Stop-WithError ('Invalid input: ' + $detailText)
}

$editTokens = @(
  'edit',
  $jobsPath,
  '--input-format', 'tsv',
  '--where', '/id',
  $equalsTextArg,
  '--count', '1',
  '--set', '/state',
  '--text', 'done'
)
$editResult = Invoke-AFData -AfTokens $editTokens
if ($editResult.ExitCode -ne 0) {
  $detailText = $editResult.StdErr.Trim()
  if ([string]::IsNullOrEmpty($detailText)) {
    $detailText = $editResult.StdOut.Trim()
  }
  Stop-WithError ('Update failed: ' + $detailText)
}

exit 0
