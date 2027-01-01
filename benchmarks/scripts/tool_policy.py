"""Install private guest commands and capture denials outside the script's streams."""

import json
import os
from pathlib import Path
import shutil


def install(directory, utilities, blocked):
    """Choose the stub before creating a symlink. Never write through a system link."""
    for name in dict.fromkeys((*utilities, *blocked)):
        if not name or name in (".", "..", "afdata") or Path(name).name != name:
            raise ValueError("Expected a utility name")
        dest = directory / name
        if name in blocked:
            with dest.open("xb") as target:
                target.write(Path(__file__).with_name("deny-tool.sh").read_bytes())
            dest.chmod(0o700)
        else:
            location = shutil.which(name, path=os.defpath)
            if not location:
                raise ValueError("Required Unix utility unavailable: " + name)
            dest.symlink_to(location)


def guarded(command, diagnostic):
    # The caller starts a fresh process group. The stub can stop this one
    # shell invocation, leaving the Pi session and its next tool call alive.
    launcher = 'export AFDATA_JOB_PID=$$; exec 9>"$1" || exit 126; shift; exec "$@"'
    return ["/bin/bash", "-c", launcher, "job", str(diagnostic), *command]


def read_denial(diagnostic, blocked):
    with diagnostic.open("rb") as stream:
        line = stream.readline(65536)
    if not line:
        return None
    # Return only trusted fields, even if a script wrote its own data to FD 9.
    event = json.loads(line)
    error = event["error"]
    name = error["command_name"]
    if error["code"] != "shell_command_not_allowed" or name not in blocked:
        raise ValueError("Invalid command denial")
    failure = dict(code="shell_command_not_allowed", command_name=name, message="Command disabled")
    if blocked[name]:
        failure["alternatives"] = blocked[name]
    return dict(kind="error", error=failure)
