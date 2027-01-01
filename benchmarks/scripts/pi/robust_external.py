"""Score the four pinned external exercises in fresh Linux guests, without model access."""

import argparse
import json
import os
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from robust import EXTERNAL, completed_session, pilot, save, sha, terminal, transfer
from robust_cases import json_layout


def inputs(args, task, suite):
    data = (terminal.sources(args.root, task) if task in terminal.TARGETS
            else transfer.read_inputs(args, task))
    if suite == "original":
        return data
    if task == "logs":
        # A permutation of records within each file preserves all severity counts.
        data["environment/log_generator_deterministic.py"] += b"""
from pathlib import Path
files = [p for p in Path(output_dir).rglob('*') if p.is_file()]
assert files
for path in files:
    path.write_bytes(b'\\r\\n'.join(reversed(path.read_bytes().splitlines())) + b'\\r\\n')
"""
        return data
    if task == "adoption":
        names = [p for p in data if p.startswith("environment/") and p.endswith(".json")]
    elif task == terminal.MERGE:
        names = ["environment/data/source_a/users.json"]
    else:
        names = ["environment/" + p for p in terminal.REQUESTS]
    if not names:
        raise ValueError("Missing JSON inputs")
    for name in names:
        old = data[name]
        data[name] = json_layout(old, task == terminal.BATCH)
        if old == data[name]:
            raise ValueError("Unchanged input " + name)
        if task == terminal.BATCH:
            # The integrity check still compares the actual files from the guest.
            # Only the two expected fixture digests differ in this local variant.
            tests = "tests/test_outputs.py"
            if data[tests].count(sha(old).encode()) != 1:
                raise ValueError("Unexpected test revision")
            data[tests] = data[tests].replace(sha(old).encode(), sha(data[name]).encode())
    return data


def replay(args, task, data, arm, source, audit=None):
    if source is None and task in terminal.TARGETS:
        return 0, terminal.reference_outputs(args, task, data)
    with pilot.linux(args.runtime, cpus=1, memory="2g") as guest:
        if task in terminal.TARGETS:
            worker, _ = terminal.setup(args, guest, task, data, arm)
        else:
            binary = None if arm == "portable_unix" else args.linux
            worker, _ = transfer.prepare(guest, arm, binary, task, data)
        code = 0
        if source is None:
            transfer.oracle(guest, task, data)
        elif source:
            if audit is not None:
                import operation_audit
                operation_audit.enable(guest)
            pilot.require_result([worker], dict(op="write", path="solution.sh", content=source.decode()))
            result = pilot.require_result([worker], dict(op="bash", command="/bin/bash solution.sh"))["Linux"]
            code = result["code"]
            if audit is not None:
                audit.extend(operation_audit.operations(guest))
        else:
            code = 127
        if task in terminal.TARGETS:
            return code, terminal.export(guest, task)
        outputs = {}
        for name in transfer.OUTPUTS[task]:
            reply = pilot.invoke(worker, dict(op="read", path=name))
            if "result" in reply:
                outputs[name] = reply["result"].encode()
            elif reply.get("error") != name:
                raise ValueError("Failed to read " + name)
        return code, outputs


def grade(args, row, suite):
    slot, task = row["slot"], row["task"]
    data = inputs(args, task, suite)
    arm = "portable_unix" if row["condition"] in ("unix", "control") else "portable_afdata"
    source = None
    if slot:
        folder = args.runs / f"slot-{slot:03d}"
        info = completed_session(folder)
        model = json.loads((args.runs / "plan.json").read_bytes())["model"]
        if info["model"] != model or any(info[k] != v for k, v in row.items()):
            raise ValueError(f"Unfinished or changed trial {slot}")
        source = (folder / "solution.sh").read_bytes() if info.get("script_sha256") else b""
        if source and sha(source) != info["script_sha256"]:
            raise ValueError(f"Changed solution {slot}")
        if arm != "portable_unix" and sha(args.linux.read_bytes()) != info["binary_sha256"]:
            raise ValueError("Changed executable")
    code, outputs = replay(args, task, data, arm, source)
    if task in terminal.TARGETS:
        result = terminal.verify(args, task, data, outputs)
        checks = result["checks"]
        if task == terminal.MERGE:
            for key in ("all_users", "integer_ids", "all_conflicts"):
                checks[key] = result["detail"].get(key, False)
    else:
        checks = transfer.verify(args.runtime, task, data, outputs)
    passed = code == 0 and bool(checks) and all(value == 1 for value in checks.values())
    record = dict(**row, suite=suite, passed=passed, exit_code=code, checks=checks,
                  script_sha256=sha(source) if source else None,
                  outputs={p: sha(b) for p, b in outputs.items()},
                  input_sha256={k: sha(v) for k, v in data.items() if k.startswith("environment/")})
    if slot:
        record["model"] = model
        if row["condition"] == "required" and source:
            record["operations"] = []
            replay(args, task, data, arm, source, audit=record["operations"])
    save(args.out / f"{slot:03d}-{task}-{suite}.json", record)
    print(slot, task, suite, passed, code, [k for k, v in checks.items() if v != 1], flush=True)


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", required=True)
    for field in ("runs", "out", "root", "inputs", "linux"):
        parser.add_argument("--" + field, type=Path, required=True)
    parser.add_argument("--controls", action="store_true")
    parser.add_argument("--first", type=int, default=1)
    parser.add_argument("--last", type=int, default=123)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    rows = ([dict(slot=0, condition="control", task=t, dataset="external") for t in EXTERNAL]
            if args.controls else [r for r in json.loads((args.runs / "plan.json").read_bytes())["slots"] if r["task"] in EXTERNAL
                                   and args.first <= r["slot"] <= args.last])
    for row in rows:
        for suite in ("original", "layout"):
            grade(args, row, suite)


if __name__ == "__main__":
    main()
