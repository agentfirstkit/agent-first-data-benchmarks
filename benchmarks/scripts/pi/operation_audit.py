"""Probe real executions inside disposable Linux guests, using the grading probe."""

import json
from pathlib import Path

import transfer


def enable(guest):
    # The wrapper and its logs are owned by the same unprivileged guest user.
    wrapper = (Path(__file__).resolve().parents[1] / "audit-cli.sh").read_bytes()
    transfer.container_command(guest, ["/bin/bash", "-ec", """
cd /tmp/pi-tools/bin
mkdir real ../operations
mv afdata real/afdata
cat > afdata
chmod 700 afdata
"""], b"#!/bin/bash\nexport AFDATA_AUDIT_DIR=/tmp/pi-tools/operations\n" + wrapper)


def operations(guest):
    data = transfer.container_command(guest, ["/usr/bin/python3", "-I", "-c", """
import json, pathlib
for f in pathlib.Path('/tmp/pi-tools/operations').glob('*.meta'):
    print(json.dumps(json.loads(f.read_bytes())))
"""])
    return successful(json.loads(line) for line in data.splitlines())


def successful(calls):
    return [c["operation"] for c in calls if c["status"] == 0
            and c["operation"] not in ("discovery", "shell", "other")]
