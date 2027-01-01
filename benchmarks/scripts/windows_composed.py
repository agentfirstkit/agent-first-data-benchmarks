"""Trusted PowerShell implementations of the three composition workloads."""

import json
import os
from pathlib import Path
import tempfile

from run import grade

SCRIPTS = {
    "routing": r"""
if (!(Test-Afdata equals "$root/policy.json" /enabled --equals-json true)) { exit 0 }
if (Test-Afdata equals "$root/primary.json" /healthy --equals-json true) {
    $source = 'primary'
} else {
    Invoke-AfdataStep assert equals "$root/backup.json" /healthy --equals-json true
    $source = 'backup'
}
Invoke-AfdataStep query --directory "$root/$source" --suffix .json --require /live --type boolean --where /live --equals-json true --select /name --nonempty --sort --unique --replace --output-file "$root/routes.json"
""",
    "quorum": r"""
if (Test-Afdata equals "$root/state.json" /frozen --equals-json true) { exit 0 }
$votes = 0
foreach ($id in 'a','b','c') {
    Invoke-AfdataStep assert equals "$root/$id.json" /veto --equals-json true --not
    if (Test-Afdata equals "$root/$id.json" /approve --equals-json true) { $votes++ }
}
if ($votes -ge 2) {
    Invoke-AfdataStep set "$root/state.json" /channel --require-type string --text stable
}
""",
    "rollout": r"""
if (!(Test-Afdata equals "$root/release.json" /authorized --equals-json true)) { exit 0 }
$pending = @()
foreach ($path in "$root/app.json","$root/worker.json") {
    $mode = afdata read --raw $path /mode
    if ($LASTEXITCODE) { exit 1 }
    if ($mode -ceq '"modern"') { continue }
    if ($mode -cne '"legacy"') { exit 1 }
    Invoke-AfdataStep assert equals $path /ready --equals-json true
    $pending += $path
}
foreach ($path in $pending) {
    Invoke-AfdataStep set $path /mode --text modern
}
""",
}


def main():
    if os.name != "nt" or not Path.cwd().parent.name.startswith("afd-"):
        raise SystemExit("Expected the Windows VM workspace")
    kit = Path("cli/src/shell/steps.ps1").read_text()
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "reference.ps1"
        for task, body in SCRIPTS.items():
            path.write_text("param([string]$root)\n$ErrorActionPreference='Stop'\n" + kit + body + "\nexit 0\n")
            trial = grade(task, path, "minimal", "reference", 1, os.environ["AFDATA_BIN"])
            print(json.dumps(trial), flush=True)
            if any(c["verdict"] != "pass" for c in trial["cases"]):
                raise SystemExit("Failed reference " + task)


if __name__ == "__main__":
    main()
