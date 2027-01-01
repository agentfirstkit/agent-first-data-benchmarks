"""Opt-in checks for ordinary scripts before any fixture is exposed."""

import json
import subprocess

import profiles

FORBIDDEN = {
    "bash": ("jq", "yq", "grep", "find", "sed", "tr", "awk", "sort", "uniq", "python", "python3", "cp", "mv", "rm"),
    "powershell": (
        "ConvertFrom-Json",
        "ConvertTo-Json",
        "Set-Content",
        "Copy-Item",
        "Move-Item",
        "Remove-Item",
    ),
}


def forbidden(shell, python):
    return tuple(n for n in FORBIDDEN[shell] if not (python and n == "python3"))


def violations(binary, shell, source, *, python=False):
    return check_commands(binary, shell, source, require_afdata=not python,
                          disallowed=forbidden(shell, python))


def check_commands(binary, shell, source, *, require_afdata, disallowed):
    command = [
        str(binary),
        "shell",
        "check",
        "--shell",
        shell,
    ]
    if require_afdata:
        command.extend(["--require-command", "afdata"])
    for name in disallowed:
        command.extend(["--forbid-command", name])
    proc = subprocess.run(
        [*command, "-"], input=source, capture_output=True, timeout=30, check=False
    )
    if not proc.returncode:
        return []
    error = json.loads(proc.stderr)["error"]
    if error["code"] != "shell_check_failed":
        raise ValueError("shell checker unavailable: " + error["code"])
    return error["violations"]


def comparison(binary, arm, source):
    """Apply the same Bash and interpreter checks, plus any explicit command policy."""
    if arm == "guide":
        return []
    if arm in profiles.RESTRICTED:
        return violations(binary, "bash", source, python=arm == "hybrid")
    blocked = profiles.interceptions(arm)
    disallowed = ("python", "python3", *blocked) if arm in profiles.PI_ARMS else ()
    if arm in profiles.BASELINES:
        disallowed += ("afdata",)
    return check_commands(binary, "bash", source, require_afdata=bool(blocked), disallowed=disallowed)


def correction(original, source, issues):
    return (
        original
        + "\nPrior answer:\n"
        + source
        + "\nStatic diagnostics:\n"
        + json.dumps(issues)
        + "\nReturn one corrected script. No other text."
    )
