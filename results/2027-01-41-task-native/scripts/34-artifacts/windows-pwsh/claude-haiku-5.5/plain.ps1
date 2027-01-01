$ErrorActionPreference = 'Stop'

$script:Written = New-Object System.Collections.ArrayList

function Fail([string]$message) {
    [Console]::Error.WriteLine('error: ' + $message)
    exit 1
}

function Test-IsLink($item) {
    return (([int]$item.Attributes) -band ([int][IO.FileAttributes]::ReparsePoint)) -ne 0
}

function Get-PlainDirectory([string]$path, [string]$label) {
    $it = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($null -eq $it) { Fail "$label is missing" }
    if (-not $it.PSIsContainer) { Fail "$label is not a directory" }
    if (Test-IsLink $it) { Fail "$label is a link" }
    return $it
}

function Invoke-Main {
    $argv = @($args)
    if ($argv.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
    $rootText = [string]$argv[0]
    if ($rootText.Length -eq 0) { Fail 'ROOT is empty' }

    $rootItem = Get-PlainDirectory $rootText 'ROOT'
    $rootPath = $rootItem.FullName

    $buildDir = Get-PlainDirectory ([IO.Path]::Combine($rootPath, 'build')) 'build'
    $stageDir = Get-PlainDirectory ([IO.Path]::Combine($rootPath, 'stage')) 'stage'

    # Enumerate build/ recursively, including hidden and system entries.
    $candidates = New-Object System.Collections.ArrayList
    $stack = New-Object System.Collections.Stack
    $stack.Push($buildDir.FullName)
    while ($stack.Count -gt 0) {
        $dirPath = [string]$stack.Pop()
        $children = @(Get-ChildItem -LiteralPath $dirPath -Force)
        foreach ($child in $children) {
            if (Test-IsLink $child) { Fail 'link found under build' }
            if ($child.PSIsContainer) {
                $stack.Push($child.FullName)
            }
            elseif ($child.Name.EndsWith('.zip', [StringComparison]::Ordinal)) {
                [void]$candidates.Add($child)
            }
        }
    }

    if ($candidates.Count -ne 2) {
        Fail ('expected exactly 2 .zip files under build, found ' + $candidates.Count)
    }
    $first = $candidates[0]
    $second = $candidates[1]
    if ([string]::Equals($first.Name, $second.Name, [StringComparison]::OrdinalIgnoreCase)) {
        Fail 'duplicate basenames'
    }

    # Validate all destinations and read all sources before writing anything.
    $plans = New-Object System.Collections.ArrayList
    foreach ($c in $candidates) {
        if ($c.PSIsContainer -or (Test-IsLink $c)) { Fail 'source is not a regular file' }
        $dest = [IO.Path]::Combine($stageDir.FullName, $c.Name)
        $existing = Get-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
        if ((Test-Path -LiteralPath $dest) -or ($null -ne $existing)) {
            Fail ('destination already exists: ' + $c.Name)
        }
        $plan = [pscustomobject]@{ Source = $c.FullName; Target = $dest; Bytes = $null }
        $plan.Bytes = [IO.File]::ReadAllBytes($c.FullName)
        [void]$plans.Add($plan)
    }

    # Copy bytes; CreateNew guarantees no overwrite.
    foreach ($plan in $plans) {
        $fs = [IO.FileStream]::new($plan.Target, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        [void]$script:Written.Add($plan.Target)
        try {
            $fs.Write($plan.Bytes, 0, $plan.Bytes.Length)
            $fs.Flush()
        }
        finally {
            $fs.Dispose()
        }
    }
}

try {
    Invoke-Main @args
}
catch {
    foreach ($w in $script:Written) {
        Remove-Item -LiteralPath $w -Force -ErrorAction SilentlyContinue
    }
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}

exit 0
