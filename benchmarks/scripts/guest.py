"""Guest side of tart_vm.py. Never execute candidates on the controller."""

import json
import os
from pathlib import Path
import subprocess
import sys


def require_guest():
    if Path.cwd() != Path("/private/tmp/afdata-bench") or not subprocess.check_output(
        ["/usr/sbin/sysctl", "-n", "hw.model"]
    ).startswith(b"VirtualMac"):
        raise SystemExit("Expected the disposable macOS guest")


def tool_inventory():
    """Identify guest programs on the unrestricted search path before replay."""
    import hashlib
    import shutil
    import preflight
    import profiles
    tools = {}
    for name in dict.fromkeys((*preflight.FORBIDDEN["bash"], *profiles.UNIX_TOOLS, "sh", "bash")):
        path = shutil.which(name, path=os.defpath)
        if not path:
            tools[name] = None
            continue
        tools[name] = dict(path=path, sha256=hashlib.sha256(Path(path).read_bytes()).hexdigest())
        if name in ("jq", "python3", "bash"):
            version = subprocess.run([path, "--version"], capture_output=True, timeout=5,
                                     env={"PATH": os.defpath, "LC_ALL": "C"}, text=True)
            if not version.returncode and version.stdout.strip():
                tools[name]["version"] = version.stdout.splitlines()[0]
    return dict(path=os.defpath, tools=tools)


def trace_case(row, cases, script):
    """Optional post-score investigation. Never show traces to a candidate."""
    import tempfile
    from run import environment, trial_directory

    target = row["trace_case"]
    case, = (c for suite, c in cases if [suite, c.name] == target)
    with trial_directory() as base:
        binary = os.environ["AFDATA_BIN"] if row["arm"] == "portable_afdata" else None
        env = environment(base, binary, unix=True)
        work = base / "work"
        root = work / "work dir"
        root.mkdir(parents=True)
        for name in case.directories:
            (root / name).mkdir(parents=True, exist_ok=True)
        for name, data in case.before.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        copied = work / "candidate.sh"
        copied.write_bytes(script.read_bytes())
        with tempfile.TemporaryFile() as trace:
            result = subprocess.run(["/bin/bash", "-x", copied, root.name if case.relative else root, *case.args],
                                    cwd=work, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                    stderr=trace, timeout=30)
            trace.seek(max(0, trace.tell() - 1600))
            output = None
            if case.json_output:
                file = root / case.json_output
                if file.is_file() and not file.is_symlink():
                    with file.open("rb") as stream:
                        output = stream.read(512).decode(errors="replace")
            print(json.dumps(dict(task=row["task"], slot=row["slot"], model=row["model"], case=target,
                                  output=output, exit=result.returncode,
                                  stderr=trace.read().decode(errors="replace"))), flush=True)


def main(mode):
    linux = sys.platform == "linux" and Path.cwd() == Path("/work/src")
    if not linux or mode not in ("reviewed", "prompts"):
        require_guest()
    from run import ARMS, grade, policy, prompt
    from tasks import TASKS
    import paired
    import profiles
    from composition import COMPOSED

    if mode == "prompts":
        for task in TASKS:
            for arm in ARMS:
                if TASKS[task] in paired.TASKS and arm not in profiles.ARMS:
                    continue
                if TASKS[task] in COMPOSED and arm not in ("guide", "minimal", *profiles.DEFAULT_ARMS):
                    continue
                if arm in policy.ARMS and task not in policy.TASKS:
                    continue
                print(
                    json.dumps(
                        dict(task=task, arm=arm, prompt=prompt(task, "bash", arm))
                    )
                )
    elif mode == "references":
        for script in (
            ["run.py", "self-test"],
            ["device.py"],
            ["device.py", "--holdout"],
            ["pipelines.py"],
            ["composed_refs.py"],
        ):
            subprocess.run(
                [sys.executable, "-B", "benchmarks/scripts/" + script[0], *script[1:]],
                check=True,
            )
    elif mode == "reviewed":
        rows = json.loads(Path("reviewed.json").read_text())
        if any("delivery" in row for row in rows):
            from delivery import run_batch
            for result in run_batch(rows, os.environ["AFDATA_BIN"]):
                print(json.dumps(result), flush=True)
            return
        inventory = tool_inventory() if any(r.get("audit_cli") for r in rows) else None
        for index, row in enumerate(rows):
            folder = Path("candidates") / str(index)
            distinct = None
            if "robust" in row:
                import robust_cases
                import run
                run.TASKS[row["task"]] = robust_cases.TASKS[row["task"]]
                if row.get("robust"):
                    distinct = list(robust_cases.variants(row["task"], keys_only=row.get("keys_only", False)))
                    if row.get("with_keys"):
                        distinct.extend(robust_cases.variants(row["task"], keys_only=True))
            script = folder / ("script" + Path(row["script"]).suffix)
            if row.get("trace_case") and not linux:
                trace_case(row, distinct, script)
                continue
            revision = None
            if "revision" in row:
                revision = folder / ("revision" + Path(row["revision"]).suffix)
            trial = grade(
                row["task"],
                script,
                row["arm"],
                row["model"],
                row["repetition"],
                os.environ["AFDATA_BIN"],
                revision=revision,
                skill=folder / "skill.md" if "skill" in row else None,
                normal_path=row.get("normal_path", False),
                audit_cli=row.get("audit_cli", False),
                deny_tools=row.get("deny_tools", False),
                guard=row.get("guard", False),
                diagnostic=row.get("diagnostic", False),
                refuse_target=row.get("refuse_target", False),
                case_list=[case for _, case in distinct] if distinct is not None else None,
            )
            if "robust" in row:
                trial["slot"] = row["slot"]
            if distinct is not None:
                if len(distinct) != len(trial["cases"]):
                    raise ValueError("Missing robustness cases")
                for (kind, _), result in zip(distinct, trial["cases"]):
                    result["suite"] = kind
            if row.get("audit_cli"):
                from paired_evidence import audit_counts
                trial["audit_counts"] = audit_counts(trial)
            if index == 0 and inventory:
                trial["system_tools"] = inventory
            trial["guest_os"] = os.uname().release if linux else subprocess.check_output(
                ["/usr/bin/sw_vers", "-productVersion"], text=True
            ).strip()
            print(json.dumps(trial), flush=True)
    else:
        raise SystemExit("Unknown guest operation")


if __name__ == "__main__":
    main(sys.argv[1])
