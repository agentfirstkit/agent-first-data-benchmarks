$ErrorActionPreference = 'Stop'

function Stop-Run {
    param([string]$Message)
    [Console]::Error.WriteLine('error: ' + $Message)
    exit 1
}

function ConvertTo-WinArg {
    param([string]$Text)
    if ($Text.Length -gt 0 -and $Text.IndexOfAny([char[]]' "	') -lt 0) {
        return $Text
    }
    $s = $Text -replace '(\\+)$', '$1$1'
    $s = $s -replace '(\\*)"', '$1$1\"'
    return '"' + $s + '"'
}

function Invoke-Afdata {
    param([string[]]$CmdArgs)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'afdata.exe'
    $psi.Arguments = (@($CmdArgs | ForEach-Object { ConvertTo-WinArg $_ })) -join ' '
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $psi.StandardOutputEncoding = $utf8
    $psi.StandardErrorEncoding = $utf8
    $proc = [System.Diagnostics.Process]::Start($psi)
    $proc.StandardInput.Close()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $outText = $proc.StandardOutput.ReadToEnd()
    $proc.WaitForExit()
    $errText = $errTask.Result
    return New-Object PSObject -Property @{ Code = $proc.ExitCode; Out = $outText; Err = $errText }
}

function Test-Link {
    param($Item)
    return (($Item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
}

function ConvertTo-JsonString {
    param([string]$Text)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if ($ch -eq '"') { [void]$sb.Append('\"') }
        elseif ($ch -eq '\') { [void]$sb.Append('\\') }
        elseif ($code -eq 8) { [void]$sb.Append('\b') }
        elseif ($code -eq 12) { [void]$sb.Append('\f') }
        elseif ($code -eq 10) { [void]$sb.Append('\n') }
        elseif ($code -eq 13) { [void]$sb.Append('\r') }
        elseif ($code -eq 9) { [void]$sb.Append('\t') }
        elseif ($code -lt 32) { [void]$sb.Append('\u' + $code.ToString('x4')) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

try {
    $argList = @($args)
    if ($argList.Count -ne 1) {
        Stop-Run 'usage: solution.ps1 ROOT'
    }
    $rootArg = [string]$argList[0]
    if (-not (Test-Path -LiteralPath $rootArg -PathType Container)) {
        Stop-Run 'ROOT is not a directory'
    }
    $rootItem = Get-Item -LiteralPath $rootArg -Force
    if (Test-Link $rootItem) { Stop-Run 'ROOT is a link' }
    $rootFull = $rootItem.FullName

    $inDir = [System.IO.Path]::Combine($rootFull, 'in')
    if (-not (Test-Path -LiteralPath $inDir -PathType Container)) {
        Stop-Run 'missing input directory'
    }
    $inItem = Get-Item -LiteralPath $inDir -Force
    if (Test-Link $inItem) { Stop-Run 'input directory is a link' }

    $outPath = [System.IO.Path]::Combine($rootFull, 'result.json')
    if ((Test-Path -LiteralPath $outPath) -and (-not (Test-Path -LiteralPath $outPath -PathType Leaf))) {
        Stop-Run 'result.json exists and is not a regular file'
    }

    $entries = @(Get-ChildItem -LiteralPath $inDir -Force)
    $candidates = @($entries | Where-Object {
        (-not $_.PSIsContainer) -and $_.Name.EndsWith('.json', [System.StringComparison]::Ordinal)
    })

    $ids = New-Object 'System.Collections.Generic.List[string]'
    foreach ($item in $candidates) {
        if (Test-Link $item) { Stop-Run ('link input: ' + $item.Name) }
        $file = $item.FullName

        $t = Invoke-Afdata @('type', $file, '--raw')
        if ($t.Code -ne 0) { Stop-Run ('unreadable or malformed report: ' + $item.Name) }
        if ($t.Out.TrimEnd("`r", "`n") -ne 'object') { Stop-Run ('report root is not an object: ' + $item.Name) }

        $idR = Invoke-Afdata @('read', $file, '/id', '--raw', '--to', 'text', '--require-type', 'string')
        if ($idR.Code -ne 0) { Stop-Run ('invalid id: ' + $item.Name) }
        $id = [string]$idR.Out
        if ($id.Length -eq 0) { Stop-Run ('empty id: ' + $item.Name) }

        $okR = Invoke-Afdata @('read', $file, '/ok', '--raw', '--to', 'text', '--require-type', 'boolean')
        if ($okR.Code -ne 0) { Stop-Run ('invalid ok: ' + $item.Name) }
        $okText = [string]$okR.Out
        if ($okText -eq 'true') {
            $ids.Add($id)
        }
        elseif ($okText -ne 'false') {
            Stop-Run ('invalid ok value: ' + $item.Name)
        }
    }

    $ids.Sort([System.StringComparer]::Ordinal)

    $parts = New-Object 'System.Collections.Generic.List[string]'
    foreach ($id in $ids) { $parts.Add((ConvertTo-JsonString $id)) }
    $json = '[' + ([string]::Join(',', $parts.ToArray())) + ']'
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($json)

    $tmpPath = [System.IO.Path]::Combine($rootFull, ('.result.' + [guid]::NewGuid().ToString('N') + '.tmp'))
    try {
        [System.IO.File]::WriteAllBytes($tmpPath, $bytes)
        if (Test-Path -LiteralPath $outPath -PathType Leaf) {
            Remove-Item -LiteralPath $outPath -Force
            [System.IO.File]::Move($tmpPath, $outPath)
        }
        else {
            [System.IO.File]::Move($tmpPath, $outPath)
        }
    }
    catch {
        if (Test-Path -LiteralPath $tmpPath) {
            Remove-Item -LiteralPath $tmpPath -Force
        }
        throw
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine('error: ' + $_.Exception.Message)
    exit 1
}
