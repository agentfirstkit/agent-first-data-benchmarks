$ErrorActionPreference = 'Stop'

$argList = @($args)
if ($argList.Count -ne 3) {
    [Console]::Error.WriteLine('usage: solution.ps1 ROOT OLD NEW')
    exit 2
}
$rootArg = [string]$argList[0]
$oldText = [string]$argList[1]
$newText = [string]$argList[2]

if ($oldText.Length -eq 0) {
    [Console]::Error.WriteLine('OLD must be nonempty')
    exit 2
}

$oldVar = 'AFD_SOLUTION_OLD_TEXT'
$newVar = 'AFD_SOLUTION_NEW_TEXT'
$savedOld = [Environment]::GetEnvironmentVariable($oldVar)
$savedNew = [Environment]::GetEnvironmentVariable($newVar)

try {
    if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) {
        [Console]::Error.WriteLine('ROOT is not a directory')
        exit 1
    }
    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        [Console]::Error.WriteLine('ROOT is a link')
        exit 1
    }
    $target = [IO.Path]::Combine($rootItem.FullName, 'notice.txt')
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
        [Console]::Error.WriteLine('notice.txt is missing or not a regular file')
        exit 1
    }
    $fileItem = Get-Item -LiteralPath $target -Force
    if ($fileItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        [Console]::Error.WriteLine('notice.txt is a link')
        exit 1
    }

    # Pass text through environment variables to keep bytes literal (no argv quoting).
    [Environment]::SetEnvironmentVariable($oldVar, $oldText)
    if ($newText.Length -gt 0) {
        [Environment]::SetEnvironmentVariable($newVar, $newText)
        $newArg = '--new-env'
        $newVal = $newVar
    } else {
        $newArg = '--new='
        $newVal = $null
    }

    if ($null -ne $newVal) {
        $out = & afdata text replace $fileItem.FullName --old-env $oldVar $newArg $newVal --count 2 2>&1
    } else {
        $out = & afdata text replace $fileItem.FullName --old-env $oldVar $newArg --count 2 2>&1
    }
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        [Console]::Error.WriteLine(($out | Out-String))
        exit 1
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
finally {
    [Environment]::SetEnvironmentVariable($oldVar, $savedOld)
    [Environment]::SetEnvironmentVariable($newVar, $savedNew)
}
