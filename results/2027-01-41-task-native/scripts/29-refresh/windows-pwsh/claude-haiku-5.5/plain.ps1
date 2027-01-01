$ErrorActionPreference = 'Stop'

$strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
$tmpPath = $null

try {
    Add-Type -AssemblyName System.Web.Extensions

    $callArgs = @($args)
    if ($callArgs.Count -ne 1) { throw 'usage: solution.ps1 ROOT' }
    $rootArg = [string]$callArgs[0]
    if ([string]::IsNullOrEmpty($rootArg)) { throw 'ROOT is empty' }
    $rootPath = [IO.Path]::GetFullPath([IO.Path]::Combine((Get-Location).ProviderPath, $rootArg))

    if (-not [IO.Directory]::Exists($rootPath)) { throw 'ROOT is not a directory' }
    if ([IO.File]::GetAttributes($rootPath) -band [IO.FileAttributes]::ReparsePoint) { throw 'ROOT is a link' }

    function New-Serializer {
        $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        $ser.MaxJsonLength = [int]::MaxValue
        $ser.RecursionLimit = 1000
        return $ser
    }

    function Read-JsonObject([string]$path) {
        if (-not [IO.File]::Exists($path)) { throw "missing regular file: $path" }
        if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) { throw "link not allowed: $path" }
        $bytes = [IO.File]::ReadAllBytes($path)
        $text = $strictUtf8.GetString($bytes)
        if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
        $obj = (New-Serializer).DeserializeObject($text)
        if (-not ($obj -is [System.Collections.IDictionary])) { throw "not a JSON object: $path" }
        return $obj
    }

    function Get-CodePointKey([string]$s) {
        $sb = New-Object System.Text.StringBuilder
        $i = 0
        while ($i -lt $s.Length) {
            $c = [int]$s[$i]
            if ([char]::IsHighSurrogate($s[$i]) -and ($i + 1) -lt $s.Length -and [char]::IsLowSurrogate($s[$i + 1])) {
                $cp = [char]::ConvertToUtf32($s[$i], $s[$i + 1])
                $i += 2
            } else {
                $cp = $c
                $i += 1
            }
            [void]$sb.Append($cp.ToString('X6'))
        }
        return $sb.ToString()
    }

    # 1. settings.json
    $settings = Read-JsonObject ([IO.Path]::Combine($rootPath, 'settings.json'))
    if (-not $settings.ContainsKey('enabled') -or -not ($settings['enabled'] -is [bool])) {
        throw 'settings.enabled must be a boolean'
    }
    if (-not $settings['enabled']) { exit 0 }

    # 2. jobs/
    $jobsPath = [IO.Path]::Combine($rootPath, 'jobs')
    if (-not [IO.Directory]::Exists($jobsPath)) { throw 'jobs directory missing' }
    if ([IO.File]::GetAttributes($jobsPath) -band [IO.FileAttributes]::ReparsePoint) { throw 'jobs is a link' }

    $failedNames = New-Object System.Collections.Generic.List[string]
    foreach ($entry in [IO.Directory]::GetFileSystemEntries($jobsPath)) {
        $fileName = [IO.Path]::GetFileName($entry)
        if (-not $fileName.EndsWith('.json', [StringComparison]::Ordinal)) { continue }
        $attr = [IO.File]::GetAttributes($entry)
        if ($attr -band [IO.FileAttributes]::ReparsePoint) { throw "link not allowed: $entry" }
        if ($attr -band [IO.FileAttributes]::Directory) { continue }

        $job = Read-JsonObject $entry
        if (-not $job.ContainsKey('failed') -or -not ($job['failed'] -is [bool])) {
            throw "job.failed must be a boolean: $entry"
        }
        if (-not $job.ContainsKey('name') -or -not ($job['name'] -is [string]) -or $job['name'].Length -eq 0) {
            throw "job.name must be a nonempty string: $entry"
        }
        if ($job['failed']) { $failedNames.Add([string]$job['name']) }
    }

    # 3. sort by Unicode scalar value (keys are fixed-width hex code points)
    $keys = New-Object 'string[]' $failedNames.Count
    $names = New-Object 'string[]' $failedNames.Count
    for ($k = 0; $k -lt $failedNames.Count; $k++) {
        $keys[$k] = Get-CodePointKey $failedNames[$k]
        $names[$k] = $failedNames[$k]
    }
    if ($names.Length -gt 1) {
        [Array]::Sort($keys, $names, [StringComparer]::Ordinal)
    }

    $parts = New-Object System.Collections.Generic.List[string]
    $ser = New-Serializer
    foreach ($n in $names) { $parts.Add($ser.Serialize($n)) }
    $json = '[' + [string]::Join(',', $parts.ToArray()) + ']'
    $outBytes = $strictUtf8.GetBytes($json)

    # 4. replace failed.json atomically
    $outPath = [IO.Path]::Combine($rootPath, 'failed.json')
    if ([IO.Directory]::Exists($outPath)) { throw 'failed.json is a directory' }
    if ([IO.File]::Exists($outPath) -and ([IO.File]::GetAttributes($outPath) -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'failed.json is a link'
    }

    $tmpPath = [IO.Path]::Combine($rootPath, '.failed.json.' + [guid]::NewGuid().ToString('N') + '.tmp')
    [IO.File]::WriteAllBytes($tmpPath, $outBytes)
    if ([IO.File]::Exists($outPath)) {
        [IO.File]::Replace($tmpPath, $outPath, [NullString]::Value)
    } else {
        [IO.File]::Move($tmpPath, $outPath)
    }
    $tmpPath = $null
    exit 0
}
catch {
    if ($tmpPath -ne $null -and [IO.File]::Exists($tmpPath)) {
        try { [IO.File]::Delete($tmpPath) } catch { }
    }
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
