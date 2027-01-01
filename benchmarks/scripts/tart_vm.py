"""Host transport only. Run the grader in an offline, disposable macOS VM."""

import argparse
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import tarfile
import tempfile
import time
import uuid
from contextlib import contextmanager

sys.path.insert(0, str(Path(__file__).resolve().parent))
import profiles

ROOT = Path(__file__).resolve().parents[2]
TART = os.environ.get("TART_BIN", "tart")
GUEST = "/private/tmp/afdata-bench"

# In a disposable guest, mktemp without a template uses the user's native
# scratch directory before TMPDIR. Resolve it inside that guest, never on the host.
SANDBOX = """
set -eu
native=$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)
test -n "$native"
native=$(cd "$native" && pwd -P)
test "$native" != /
exec /usr/bin/sandbox-exec -D "WORKSPACE=$PWD" -D "SCRATCH=$native" -p \
'(version 1)(allow default)(deny network*)(deny file-write*)\
(allow file-write* (subpath (param "WORKSPACE")) (subpath (param "SCRATCH")) (literal "/dev/null"))'
""".strip()


def tart(*args, **kwargs):
    subprocess.run([TART, *args], check=True, **kwargs)


@contextmanager
def disposable(base):
    name = "afdata-" + uuid.uuid4().hex
    proc = None
    os.environ["TART_NO_AUTO_PRUNE"] = "1"
    print(f"Disposable Tart clone: {name}", file=sys.stderr, flush=True)
    # Use an unbridged socket pair. No host service reads or forwards frames.
    nic, peer = socket.socketpair(type=socket.SOCK_DGRAM)
    with nic, peer:
        try:
            tart("clone", base, name, stdout=sys.stderr)
            proc = subprocess.Popen(
                [
                    TART,
                    "run",
                    "--no-graphics",
                    "--no-audio",
                    "--no-clipboard",
                    "--no-usb-accessories",
                    "--net-fd",
                    str(nic.fileno()),
                    name,
                ],
                pass_fds=(nic.fileno(),),
                stdout=sys.stderr,
            )
            for _ in range(90):
                if proc.poll() is not None:
                    raise RuntimeError("Tart exited during boot")
                try:
                    tart(
                        "exec",
                        name,
                        "/usr/bin/true",
                        timeout=4,
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                    )
                    break
                except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                    time.sleep(2)
            else:
                raise RuntimeError("Tart guest agent unavailable")
            time.sleep(4)
            yield name
        finally:
            if proc is not None and proc.poll() is None:
                try:
                    tart("stop", name, "--timeout", "10", stdout=sys.stderr, timeout=25)
                    proc.wait(timeout=10)
                except (subprocess.SubprocessError, OSError):
                    proc.kill()
                    proc.wait()
            if (
                proc is not None
                or subprocess.run([TART, "get", name], capture_output=True).returncode
                == 0
            ):
                tart("delete", name, stdout=sys.stderr)
                print(f"Deleted Tart clone: {name}", file=sys.stderr)


def add_reviewed(add, manifest):
    add(manifest, "reviewed.json")
    for index, row in enumerate(json.loads(manifest.read_text())):
        repairs = row.get("repairs", [])
        limit = profiles.attempt_limit(row["arm"]) if "feedback" in row else 3
        if not isinstance(repairs, list) or len(repairs) >= limit or (repairs and not row.get("delivery")):
            raise ValueError("Invalid delivery repair list or budget")
        for i, file in enumerate(repairs):
            path = Path(file)
            if path.name != file or path.suffix != ".sh":
                raise ValueError("Expected a sibling Bash repair")
            add(manifest.parent / path, f"candidates/{index}/repair{i}.sh")
        if "skill" in row:
            card = Path(row["skill"])
            if card.name != row["skill"] or card.suffix != ".md":
                raise ValueError("Expected a sibling Markdown reference")
            add(manifest.parent / card, f"candidates/{index}/skill.md")
        for field in ("script", "revision"):
            if field not in row and field == "revision":
                continue
            path = Path(row[field])
            if path.name != row[field] or path.suffix not in (".sh", ".zsh", ".json"):
                raise ValueError("Expected a sibling script or argument array")
            add(
                manifest.parent / path,
                f"candidates/{index}/{field}{path.suffix}",
            )


def bundle(out, binary, manifest, skill_source, card_source):
    with tarfile.open(fileobj=out, mode="w:gz") as archive:

        def add(path, dest):
            if path.is_symlink() or not path.is_file():
                raise ValueError(f"Expected regular file: {path}")
            archive.add(path, arcname=dest, recursive=False)

        for path in sorted((ROOT / "benchmarks/scripts").glob("*.py")):
            add(path, path.relative_to(ROOT))
        for name in ("deny-tool.sh", "audit-cli.sh"):
            stub = Path("benchmarks/scripts") / name
            add(ROOT / stub, stub)
        skill = Path("skills/agent-first-data/SKILL.md")
        add(skill_source or ROOT / skill, skill)
        card = skill.parent / "references" / "guarded.md"
        add(card_source or ROOT / card, card)
        if binary:
            add(binary, "afdata")
        if manifest:
            add_reviewed(add, manifest)
    out.seek(0)


def interrupted(signum, _frame):
    signal.signal(signum, signal.SIG_IGN)
    raise SystemExit(128 + signum)


def main():
    for signum in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(signum, interrupted)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default="afdata-macos")
    parser.add_argument("--afdata", type=Path, default=ROOT / "target/gate/afdata")
    parser.add_argument("--skill", type=Path)
    parser.add_argument("--guarded-card", type=Path)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--reviewed", type=Path)
    group.add_argument("--references", action="store_true")
    group.add_argument("--prompts", action="store_true")
    args = parser.parse_args()
    mode = (
        "reviewed" if args.reviewed else "references" if args.references else "prompts"
    )
    with tempfile.TemporaryFile() as data:
        bundle(
            data,
            None if args.prompts else args.afdata,
            args.reviewed,
            args.skill,
            args.guarded_card,
        )
        with disposable(args.base) as name:
            tart(
                "exec",
                "-i",
                name,
                "/bin/bash",
                "-c",
                f"set -eu; mkdir -m 700 {GUEST}; cd {GUEST}; /usr/bin/tar xzf -",
                stdin=data,
                timeout=120,
            )
            tart(
                "exec",
                name,
                "/bin/bash",
                "-c",
                f"""
set -eu
cd {GUEST}
export TMPDIR=$PWD HOME=$PWD AFDATA_BIN=$PWD/afdata PYTHONUTF8=1
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
/usr/bin/sw_vers -productVersion >&2
/usr/bin/python3 -V >&2
{SANDBOX} /usr/bin/python3 -B benchmarks/scripts/guest.py {mode}
""",
                timeout=1200,
            )


if __name__ == "__main__":
    main()
