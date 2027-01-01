$ErrorActionPreference = 'Stop'

function Fail([string]$message) {
    [Console]::Error.WriteLine('error: ' + $message)
    exit 1
}

function Quote-Arg([string]$value) {
    $t = [regex]::Replace($value, '(\\*)"', '$1$1\"')
    $t = [regex]::Replace($t, '(\\+)$', '$1$1')
    return '"' + $t + '"'
}

function Invoke-Afdata([string[]]$cmdArgs, [byte[]]$stdinBytes) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:afdataPath
    $psi.Arguments = (($cmdArgs | ForEach-Object { Quote-Arg $_ }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $stdinStream = $proc.StandardInput.BaseStream
    if ($null -ne $stdinBytes -and $stdinBytes.Length -gt 0) {
        $stdinStream.Write($stdinBytes, 0, $stdinBytes.Length)
    }
    $proc.StandardInput.Close()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $outMs = New-Object System.IO.MemoryStream
    $proc.StandardOutput.BaseStream.CopyTo($outMs)
    $proc.WaitForExit()
    $errText = $errTask.Result
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $outText = $strictUtf8.GetString($outMs.ToArray())
    $code = $proc.ExitCode
    $proc.Dispose()
    return [pscustomobject]@{ Code = $code; Out = $outText; Err = $errText }
}

function Escape-Json([string]$value) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $value.ToCharArray()) {
        $c = [int]$ch
        if ($c -eq 34) { [void]$sb.Append('\"') }
        elseif ($c -eq 92) { [void]$sb.Append('\\') }
        elseif ($c -eq 8) { [void]$sb.Append('\b') }
        elseif ($c -eq 9) { [void]$sb.Append('\t') }
        elseif ($c -eq 10) { [void]$sb.Append('\n') }
        elseif ($c -eq 12) { [void]$sb.Append('\f') }
        elseif ($c -eq 13) { [void]$sb.Append('\r') }
        elseif ($c -lt 32 -or $c -ge 127) { [void]$sb.Append('\u' + $c.ToString('x4')) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Get-CodePointKey([string]$value) {
    # Maps UTF-16 units so that ordinal comparison of the keys equals code point order.
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $value.ToCharArray()) {
        $u = [int]$ch
        if ($u -ge 0xD800 -and $u -le 0xDFFF) { $u = $u + 0x2000 }
        elseif ($u -ge 0xE000 -and $u -le 0xFFFF) { $u = $u - 0x800 }
        [void]$sb.Append($u.ToString('X4'))
    }
    return $sb.ToString()
}

try {
    $argList = @($args)
    if ($argList.Count -ne 1) { Fail 'usage: solution.ps1 ROOT' }
    $rootArg = [string]$argList[0]
    if ($rootArg.Length -eq 0) { Fail 'ROOT is empty' }

    $afdataCmd = Get-Command -Name afdata -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $afdataCmd) { Fail 'afdata not found' }
    $script:afdataPath = [string]$afdataCmd.Source

    if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) { Fail 'ROOT is not a directory' }
    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'ROOT is a link' }
    $rootFull = $rootItem.FullName

    $srcPath = [System.IO.Path]::Combine($rootFull, 'src')
    if (-not (Test-Path -LiteralPath $srcPath -PathType Container)) { Fail 'src is missing' }
    $srcItem = Get-Item -LiteralPath $srcPath -Force
    if (($srcItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'src is a link' }

    $outPath = [System.IO.Path]::Combine($rootFull, 'names.json')
    if (Test-Path -LiteralPath $outPath) {
        $outItem = Get-Item -LiteralPath $outPath -Force
        if ($outItem.PSIsContainer -or (($outItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
            Fail 'names.json is not a regular file'
        }
    }

    $allItems = @(Get-ChildItem -LiteralPath $srcPath -Recurse -Force -ErrorAction Stop)
    foreach ($item in $allItems) {
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'src contains a link' }
    }
    $tomlFiles = @($allItems | Where-Object { -not $_.PSIsContainer -and $_.Name -ceq 'pyproject.toml' })

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $names = New-Object 'System.Collections.Generic.List[string]'
    foreach ($file in $tomlFiles) {
        $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
        try { [void]$strictUtf8.GetString($bytes) }
        catch { Fail ('not valid UTF-8: ' + $file.FullName) }

        $r = Invoke-Afdata @('read', $file.FullName, '/project/name', '--raw', '--to', 'text', '--require-type', 'string', '--input-format', 'toml') $null
        if ($r.Code -ne 0) { Fail ('invalid pyproject.toml or project.name: ' + $file.FullName) }
        if ($r.Out.Length -eq 0) { Fail ('empty project.name: ' + $file.FullName) }
        $names.Add([string]$r.Out)
    }

    $keys = New-Object 'System.Collections.Generic.List[string]'
    foreach ($n in $names) {
        $keys.Add((Get-CodePointKey $n) + ' ' + $n)
    }
    $keyArr = $keys.ToArray()
    [Array]::Sort($keyArr, [System.StringComparer]::Ordinal)

    $jsonParts = New-Object 'System.Collections.Generic.List[string]'
    foreach ($k in $keyArr) {
        $name = $k.Substring($k.IndexOf(' ') + 1)
        $jsonParts.Add((Escape-Json $name))
    }
    $json = '[' + [string]::Join(',', $jsonParts.ToArray()) + ']'
    $jsonBytes = [System.Text.Encoding]::ASCII.GetBytes($json)

    $w = Invoke-Afdata @('read', '-', '--to', 'json', '--output-file', $outPath, '--replace') $jsonBytes
    if ($w.Code -ne 0) { Fail ('writing names.json failed: ' + $w.Err) }

    exit 0
}
catch {
    Fail $_.Exception.Message
}
