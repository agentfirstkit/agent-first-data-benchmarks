"""Run two published tasks in disposable Linux guests with their own acceptance tests."""

import argparse
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import time
import urllib.request

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import pilot
from discovery import digest, require
from study import STUDY, table

PUBLIC = STUDY / "public"
LOG_URL = ("https://raw.githubusercontent.com/harbor-framework/terminal-bench-2-1/12b7565679ce5006230b820666353673a133db93/tasks/"
           "log-summary-date-ranges/")
PATHS = {"adoption": "/workspace", "logs": "/app"}
OUTPUTS = {
    "adoption": ("out/evidence/production.json", "out/evidence/staging.json",
                 "out/channel-adoption.json", ".eas/command-transcript.jsonl"),
    "logs": ("summary.csv",),
}
FOOTER = """Work directly in the Linux workspace. Produce the requested files now.
Use only Bash builtins and commands on PATH. No Python, other interpreters,
absolute executable paths, PATH changes, installations or network access.
Use the tools to inspect inputs and test your work before finishing."""


def read_inputs(args, task):
    expected = json.loads((PUBLIC / "inputs.json").read_text())[task]
    data = {}
    for name, sha in expected.items():
        file = args.inputs / task / name
        if task == "logs" and not file.exists():
            with urllib.request.urlopen(LOG_URL + name, timeout=40) as response:
                body = response.read(1 << 20)
            require(digest(body) == sha, "Unexpected source revision")
            file.parent.mkdir(parents=True, exist_ok=True)
            with file.open("xb") as stream:
                stream.write(body)
        body = file.read_bytes()
        require(digest(body) == sha, "Changed public input " + name)
        data[name] = body
    return data


def container_command(guest, argv, payload=b"", timeout=90):
    return subprocess.run([*guest, *argv], input=payload, check=True, stdout=subprocess.PIPE,
                          timeout=timeout).stdout


def admin(guest):
    """Only for pinned guest setup and upstream grading in a separate container."""
    return [guest[0], "exec", "-i", guest[-1]]


def install(guest, entries):
    # Only paths chosen by this controller enter the archive. Never extract
    # the agent's workspace or transmit its file modes and symlinks.
    with io.BytesIO() as buf:
        with tarfile.open(fileobj=buf, mode="w:gz") as archive:
            for name, body in entries.items():
                info = tarfile.TarInfo(name)
                info.size = len(body)
                archive.addfile(info, io.BytesIO(body))
        container_command(guest, ["tar", "-xzf", "-", "-C", "/"], buf.getvalue())


def project_files(data, prefix, target):
    return {target + name[len(prefix):]: body for name, body in data.items()
            if name.startswith(prefix)}


def verify(runtime, task, data, outputs):
    files = {PATHS[task].strip("/") + "/" + name: body for name, body in outputs.items()}
    with pilot.linux(runtime, **resources(task)) as sandbox:
        guest = admin(sandbox)
        if task == "adoption":
            files.update(project_files(data, "environment/eas-mock/", "opt/eas-mock/"))
            files.update(project_files(data, "tests/", "tests/"))
            install(guest, files)
            container_command(guest, ["/bin/sh", "/tests/test.sh"])
            result = json.loads(container_command(guest, ["cat", "/logs/verifier/reward.json"]))
            require(len(result) == 5, "Incomplete external scores")
            return result
        files["tests/test_outputs.py"] = data["tests/test_outputs.py"]
        install(guest, files)
        # Both upstream tests are plain functions with no pytest fixtures.
        program = b"""import json, runpy
tests = [v for k, v in runpy.run_path('/tests/test_outputs.py').items() if k.startswith('test_')]
assert len(tests) == 2
try:
    for test in tests:
        test()
except (AssertionError, OSError, UnicodeError):
    print(0)
else:
    print(1)
"""
        return {"summary": int(container_command(guest, ["/usr/bin/python3", "-I", "-"], program))}


def resources(task):
    return dict(cpus=2, memory="4g") if task == "adoption" else dict(cpus=1, memory="2g")


def prepare(guest, arm, binary, task, data):
    root = PATHS[task]
    # The mock records the physical project root. The verifier compares it
    # with its own resolved root in the fresh grading environment.
    container_command(admin(guest), ["install", "-d", "-o", "65534", "-g", "65534", root])
    worker = pilot.provision(guest, False, binary, arm, workspace=root)
    pilot.require_result([worker], {"op": "setup"})
    programs = ["sha256sum"]
    tools = pilot.GUEST_BASE / "bin"
    container_command(guest, ["ln", "-s", "/usr/bin/sha256sum", str(tools / "sha256sum")])
    if task == "adoption":
        install(admin(guest), project_files(data, "environment/eas-mock/", "opt/eas-mock/"))
        for name, body in project_files(data, "environment/project/", "").items():
            pilot.require_result([worker], dict(op="mkdir", path=str(Path(name).parent)))
            pilot.require_result([worker], dict(op="write", path=name, content=body.decode()))
        # Keep the interpreter used by the upstream mock out of the agent PATH.
        launcher = b'#!/bin/sh\nexec /usr/bin/python3 -I -B /opt/eas-mock/eas.py "$@"\n'
        container_command(guest, ["/bin/sh", "-ec", 'cat > "$1"; chmod 755 "$1"', "sh",
                                  str(tools / "eas")], launcher)
        programs.append("eas")
    else:
        container_command(guest, ["/usr/bin/python3", "-I", "-B", "-"],
                          data["environment/log_generator_deterministic.py"])
    return worker, programs


def oracle(guest, task, data):
    files = project_files(data, "solution/", "solution/")
    if task == "logs":
        line = b"apt-get update && apt-get install -y grep coreutils"
        require(files["solution/solve.sh"].count(line) == 1, "Upstream setup changed")
        files["solution/solve.sh"] = files["solution/solve.sh"].replace(line, b":")
    install(admin(guest), files)
    container_command(guest, ["/bin/bash", "-ec",
                              'export PATH=/tmp/pi-tools/bin:$PATH; exec bash /solution/solve.sh'],
                      timeout=180)


def run(args, task, arm, mode):
    data = read_inputs(args, task)
    binary = args.linux if arm == "portable_afdata" else None
    prompt = data["instruction.md"].decode() + "\n\n" + FOOTER
    outputs = {}
    outcome = "control"
    seconds = 0
    if mode != "noop":
        with pilot.linux(args.runtime, **resources(task)) as guest:
            worker, programs = prepare(guest, arm, binary, task, data)
            if mode == "reference":
                oracle(guest, task, data)
            else:
                started = time.monotonic()
                try:
                    outcome = pilot.agent(args, [worker], arm, prompt, workspace=Path(PATHS[task]),
                                          extra_programs=programs)
                except RuntimeError as exc:
                    if str(exc) != "Pi session failed":
                        raise
                    # Preserve any outputs for diagnosis, without crediting a failed session.
                    outcome = "interrupted"
                seconds = round(time.monotonic() - started, 3)
            for name in OUTPUTS[task]:
                reply = pilot.invoke(worker, dict(op="read", path=name))
                if "result" in reply:
                    outputs[name] = reply["result"].encode()
                else:
                    require(reply.get("error") == name, "Unable to export " + name)
    scores = verify(args.runtime, task, data, outputs)
    result = dict(task=task, arm=arm, model=args.model if mode == "agent" else mode,
                  outcome=outcome, agent_seconds=seconds, prompt_sha256=digest(prompt.encode()),
                  binary_sha256=digest(binary.read_bytes()) if binary else None,
                  outputs={name: digest(body) for name, body in outputs.items()}, scores=scores,
                  mean=sum(scores.values()) / len(scores),
                  passed=outcome in ("submitted", "control") and all(x == 1 for x in scores.values()))
    print(json.dumps(result), flush=True)
    if mode != "agent":
        require(all(x == int(mode == "reference") for x in scores.values()), "Calibration failed")
    return result


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", required=True)
    parser.add_argument("--inputs", type=Path, required=True)
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("controls")
    live = sub.add_parser("run")
    live.add_argument("slot", type=int, help="Paid request, 1-based row of the public plan")
    for name in ("out", "sdk", "key-file", "linux"):
        live.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    if args.action == "controls":
        for task in PATHS:
            for mode in ("reference", "noop"):
                run(args, task, "portable_unix", mode)
        return
    slots = table(PUBLIC / "plan.csv")
    require(1 <= args.slot <= len(slots), "Unknown public slot")
    slot = slots[args.slot - 1]
    args.model = slot["model"]
    args.inventory_offset = 0
    args.token_limit = 1200000
    args.continue_on_length = True
    args.out.mkdir(mode=0o700)
    result = run(args, slot["task"], slot["arm"], "agent")
    (args.out / "result.json").write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    main()
