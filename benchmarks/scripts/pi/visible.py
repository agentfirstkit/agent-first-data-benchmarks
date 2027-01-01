"""Run only the published examples, in an untrusted guest."""

import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile


def snapshot(root):
    return {str(f.relative_to(root)): f.read_bytes().decode(errors="replace") if f.is_file() else None
            for f in root.rglob("*") if not f.is_symlink()}


def check(example, work, zsh=False):
    root = work / "public directory"
    root.mkdir()
    for folder in example["directories"]:
        (root / folder).mkdir(parents=True, exist_ok=True)
    for name, text in example["before"].items():
        file = root / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(text.encode())
    for step in example["steps"]:
        expected = snapshot(root)
        writes = step["writes"]
        for name, text in (writes or {}).items():
            file = Path(name)
            expected[name] = text
            for directory in file.parents:
                if str(directory) != ".":
                    expected[str(directory)] = None
        prefix = ["/bin/zsh", "-f", str(Path.cwd() / "solution.zsh")] if zsh else [
            "/bin/bash", str(Path.cwd() / "solution.sh")]
        env = dict(PATH="/tmp/pi-tools/bin", HOME=str(work), TMPDIR=str(work))
        if zsh:
            env.update(PATH=str(Path.cwd() / "bin"), AFDATA_AUDIT_DIR=str(Path.cwd() / "audit"),
                       LANG=os.environ["LANG"], TMPPREFIX=str(work / "zsh"))
        command = [*prefix,
                   root.name if example["relative"] else str(root), *example["args"]]
        with tempfile.TemporaryFile() as output, subprocess.Popen(
            command, cwd=work, env=env,
            stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT, start_new_session=True
        ) as child:
            try:
                code = child.wait(timeout=6)
            except subprocess.TimeoutExpired:
                return "timeout"
            finally:
                try:
                    os.killpg(child.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            output.seek(0)
            excerpt = output.read(450).decode(errors="replace")
        actual = snapshot(root)
        out = example["json_output"]
        if out and writes is not None and out in actual:
            try:
                if json.loads(actual[out]) == json.loads(expected[out]):
                    actual[out] = expected[out]
            except (TypeError, ValueError):
                pass
        if code < 0 or code in (126, 127) or (code == 0) != (writes is not None) or actual != expected:
            diff = [k for k in sorted(set(expected) | set(actual))
                    if k not in expected or k not in actual or expected[k] != actual[k]]
            return dict(step=step["name"], exit_code=code, mismatches=diff[:8], output=excerpt)


if __name__ == "__main__":
    zsh = sys.argv[1:] == ["--zsh"]
    failures = []
    for public in json.load(sys.stdin):
        with tempfile.TemporaryDirectory() as folder:
            problem = check(public, Path(folder), zsh)
        if problem:
            failures.append(dict(example=public, observed=problem))
    if zsh:
        calls = [json.loads(path.read_bytes()) for path in Path("audit").glob("*.meta")]
        print(json.dumps(dict(failures=failures, calls=calls)))
    else:
        print(json.dumps(failures))
