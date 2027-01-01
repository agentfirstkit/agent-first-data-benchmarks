"""Invoked in a disposable guest only. One JSON request on stdin."""

import json
import os
from pathlib import Path
import resource
import signal
import subprocess
import sys
import tempfile

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import tool_policy

CONFIG = json.loads((BASE / "tools.json").read_text())
HOME = BASE / "home"
WORK = Path(CONFIG.get("workspace", HOME / "work"))
TOOLS = BASE / "bin"
LIMIT = 65536


def setup():
    HOME.mkdir()
    if "workspace" not in CONFIG:
        WORK.mkdir()
    if not WORK.is_dir() or WORK.resolve() != WORK:
        raise ValueError("Expected a real guest workspace")
    TOOLS.mkdir()
    tool_policy.install(TOOLS, CONFIG["utilities"], CONFIG["blocked"])
    if (BASE / "afdata").exists():
        (BASE / "afdata").rename(TOOLS / "afdata")
        (TOOLS / "afdata").chmod(0o700)


def shell(command, timeout):
    argv = ["/bin/bash", "--noprofile", "--norc", "-c", command]
    blocked = CONFIG["blocked"]
    if not blocked:
        return execute(argv, timeout)
    with tempfile.TemporaryDirectory(dir=HOME) as tmp:
        diagnostic = Path(tmp) / "denial.jsonl"
        result = execute(tool_policy.guarded(argv, diagnostic), timeout)
        denial = tool_policy.read_denial(diagnostic, blocked)
        if denial:
            # Append after bounding stdout so neither redirection nor verbose
            # fixture output hides the reason from the model.
            result["code"] = 126
            result["denial"] = denial
            result["text"] += json.dumps(denial, separators=(",", ":")) + "\n"
        return result


def execute(argv, timeout):
    env = dict(PATH=str(TOOLS), HOME=str(HOME), TMPDIR=str(HOME))
    with tempfile.TemporaryFile(dir=HOME) as output:
        resource.setrlimit(resource.RLIMIT_FSIZE, (8 << 20, 8 << 20))
        with subprocess.Popen(
            argv,
            cwd=WORK, env=env, start_new_session=True, stdin=subprocess.DEVNULL,
            stdout=output, stderr=subprocess.STDOUT,
        ) as proc:
            try:
                code = proc.wait(timeout=min(30, timeout or 30))
            except subprocess.TimeoutExpired:
                code = 124
            finally:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
        output.seek(0)
        data = output.read(16001)
    text = data[:16000].decode("utf-8", errors="replace")
    if len(data) > 16000:
        text += "\n[output truncated]"
    return dict(code=code if code >= 0 else 128 - code, text=text)


def request(op, path="", **args):
    if op == "setup":
        setup()
        return shell('echo "$BASH_VERSION"; ls "$PATH"', 10)
    if op == "bash":
        return shell(args["command"], args.get("timeout"))
    file = (WORK / path).resolve()
    file.relative_to(WORK)
    if op == "mkdir":
        file.mkdir(parents=True, exist_ok=True)
    elif op == "write":
        if file.exists() and not file.is_file():
            raise ValueError("Not a regular file")
        data = args["content"].encode("utf-8")
        if len(data) > LIMIT:
            raise ValueError("File too large")
        file.write_bytes(data)
    elif op in ("read", "access"):
        if not file.is_file():
            raise FileNotFoundError(path)
        if op == "read":
            if file.stat().st_size > LIMIT:
                raise ValueError("File too large")
            return file.read_bytes().decode("utf-8")
    else:
        raise ValueError("Unknown operation")


if __name__ == "__main__":
    try:
        print(json.dumps({"result": request(**json.load(sys.stdin))}))
    except (OSError, ValueError, RuntimeError) as exc:
        print(json.dumps({"error": str(exc)}))
