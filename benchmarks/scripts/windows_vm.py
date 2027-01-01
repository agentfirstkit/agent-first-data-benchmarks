"""Transport reviewed reference tests into a disposable Windows VM workspace."""

import argparse
import base64
from pathlib import Path
import subprocess
import sys
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=2222)
    parser.add_argument("--shell-only", action="store_true", help="Run the PowerShell kit and parser checks only")
    args = parser.parse_args()
    port = str(args.port)
    name = "afd-" + uuid.uuid4().hex

    def remote(script, timeout=60):
        prefix = (
            "$ErrorActionPreference='Stop';$ProgressPreference='SilentlyContinue';"
            "$d=Join-Path $env:USERPROFILE '" + name + "';"
        )
        payload = base64.b64encode((prefix + script).encode("utf-16le")).decode()
        subprocess.run(
            [
                "ssh",
                "-oBatchMode=yes",
                "-oConnectTimeout=10",
                "-p",
                port,
                "localhost",
                "powershell -NoProfile -NonInteractive -EncodedCommand " + payload,
            ],
            check=True,
            timeout=timeout,
        )

    with tempfile.TemporaryDirectory() as temp:
        tar = Path(temp) / "bundle.tar"
        subprocess.run(
            [sys.executable, "-I", "benchmarks/scripts/source_bundle.py", str(tar)],
            check=True,
            cwd=ROOT,
        )
        remote("New-Item -ItemType Directory -Path $d | Out-Null")
        try:
            subprocess.run(
                [
                    "scp",
                    "-q",
                    "-oBatchMode=yes",
                    "-P",
                    port,
                    str(tar),
                    "localhost:" + name + "/bundle.tar",
                ],
                timeout=180,
                check=True,
            )
            remote(
                ("$env:AFDATA_SHELL_ONLY='1';" if args.shell_only else "$env:AFDATA_SHELL_ONLY='0';") + r"""
Set-Location $d
& tar.exe xf bundle.tar
if ($LASTEXITCODE) { exit $LASTEXITCODE }
& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File .\src\benchmarks\scripts\windows_guest.ps1
exit $LASTEXITCODE
""",
                1800,
            )
        finally:
            remote(r"""
for ($i=0;$i -lt 6 -and (Test-Path -LiteralPath $d);$i++) {
  & cmd.exe /d /c ('rd /s /q "\\?\'+$d+'"')
  Start-Sleep -Seconds 1
}
if (Test-Path -LiteralPath $d){throw "Cleanup failed for $d"}
[Console]::Error.WriteLine("Removed Windows workspace "+$d)
""")


if __name__ == "__main__":
    main()
