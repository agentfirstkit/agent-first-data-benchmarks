"""Verify a complete Windows PowerShell script, including its terminal event."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

POWERSHELL = ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned", "-File"]


def check_session(folder, binary):
    # Start with a legacy code page even on a UTF-8 machine. The first import
    # must be readable before it can set the encoding for subsequent commands.
    (folder / "session.ps1").write_text(r"""
$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = [Console]::OutputEncoding = [Text.Encoding]::GetEncoding(437)
$OutputEncoding = [Text.Encoding]::ASCII
$kit = afdata shell powershell
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$load = [ScriptBlock]::Create(($kit -join [Environment]::NewLine))
. $load
$pipeline = $OutputEncoding
. $load
if (![Object]::ReferenceEquals($pipeline, $OutputEncoding)) { throw 'Replaced UTF-8' }
if ([Console]::InputEncoding.CodePage -ne 65001 -or [Console]::OutputEncoding.CodePage -ne 65001 -or
    $OutputEncoding.CodePage -ne 65001 -or $OutputEncoding.GetPreamble().Length) { throw 'Encoding' }
# The console may already be UTF-8 while the native pipeline still writes a BOM.
$OutputEncoding = [Text.Encoding]::UTF8
. $load
if ($OutputEncoding.GetPreamble().Length) { throw 'Unexpected BOM' }
$value = '{"name":"中文雪🍵"}' | afdata read --raw --to text - /name
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
[Console]::WriteLine($value)
[Console]::Error.WriteLine('中文错误')
""", encoding="utf-8-sig")
    env = dict(os.environ, PATH=str(Path(binary).parent) + os.pathsep + os.environ["PATH"])
    out = subprocess.run(
        [*POWERSHELL, "session.ps1"],
        cwd=folder, env=env, capture_output=True, timeout=30,
    )
    assert out.returncode == 0, out
    assert out.stdout.decode().strip() == "中文雪🍵", out
    assert out.stderr.decode().strip() == "中文错误", out


def main():
    if os.name != "nt" or not Path.cwd().parent.name.startswith("afd-"):
        raise SystemExit("Expected the Windows VM workspace")
    binary = os.environ["AFDATA_BIN"]
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        kit = subprocess.check_output([binary, "shell", "powershell"])
        assert kit.isascii()
        check_session(folder, binary)
        (folder / "kit.ps1").write_bytes(kit)
        (folder / "job.ps1").write_text("""
. "$PSScriptRoot/kit.ps1"
Invoke-AfdataStep get app.json
if (Test-Afdata equals app.json /live --equals-json true) {
    Invoke-AfdataStep set app.json /done --json true
}
& $env:AFDATA_BIN emit result done
""")
        for data, ok, enabled in [
            ('{"live":false,"done":false}', True, False),
            ('{"live":true,"done":false}', True, True),
            ('{"live":1,"done":false}', False, False),
            ("{", False, False),
        ]:
            target = folder / "app.json"
            target.write_text(data)
            out = subprocess.run(
                [*POWERSHELL, "job.ps1"],
                cwd=folder,
                capture_output=True,
                timeout=30,
            )
            assert (out.returncode == 0) == ok, out
            assert not (out.stderr if ok else out.stdout), out
            event = json.loads(out.stdout if ok else out.stderr)
            assert event["kind"] == ("result" if ok else "error"), event
            if ok:
                assert json.loads(target.read_text())["done"] is enabled
            else:
                assert target.read_text() == data
    for source, ok in [
        ('afdata bool boolean "$file" /enabled 2>$null', False),
        ('Test-Afdata boolean "$file" /enabled', False),
        ('Invoke-AfdataStep bogus "$file"', False),
        ('afdata bool equals "$file" /enabled --equals-json true', True),
        ('afdata $verb "$file"', True),
        ('afdata get config.json /value', True),
    ]:
        check = subprocess.run(
            [binary, "shell", "check", "--shell", "powershell", "-"],
            input=source.encode(), capture_output=True, timeout=30,
        )
        assert check.returncode == (0 if ok else 1), check
        if not ok:
            event = json.loads(check.stderr)
            assert event["error"]["violations"][0]["code"] == "cli_unknown_command", event
    for source, expected in [
        (r"& 'C:\Tools\Sort-Object' data", 1),
        (r"Write-Output 'C:\Tools\Sort-Object'", 0),
    ]:
        checked = subprocess.run(
            [binary, "shell", "check", "--shell", "powershell",
             "--forbid-command", "sort-object", "-"],
            input=source.encode(), capture_output=True, timeout=30,
        )
        assert checked.returncode == expected, checked
        if expected:
            issue = json.loads(checked.stderr)["error"]["violations"][0]
            assert issue["rule_id"] == "forbidden_command", issue
    print("PowerShell step checks passed", file=sys.stderr)


if __name__ == "__main__":
    main()
