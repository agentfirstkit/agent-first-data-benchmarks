"""Sample two pinned Terminal-Bench tasks using the Pi bridge and offline Linux guests."""

import argparse
import base64
from collections import Counter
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
from transfer import admin, container_command, install, project_files

REVISION = "12b7565679ce5006230b820666353673a133db93"
SOURCE = f"https://raw.githubusercontent.com/harbor-framework/terminal-bench-2-1/{REVISION}/tasks"
PLAN = STUDY / "terminal"
MERGE = "multi-source-data-merger"
BATCH = "llm-inference-batching-scheduler"
PLANS = [f"task_file/output_data/plan_b{i}.jsonl" for i in (1, 2)]
REQUESTS = [f"task_file/input_data/requests_bucket_{i}.jsonl" for i in (1, 2)]
TARGETS = {MERGE: ["merged_users.parquet", "conflicts.json"], BATCH: PLANS + REQUESTS}


def sources(root, task, fetch=False):
    files = {}
    for name, checksum in json.loads((PLAN / "inputs.json").read_text())[task].items():
        path = root / "inputs" / task / name
        if fetch and not path.exists():
            with urllib.request.urlopen(f"{SOURCE}/{task}/{name}", timeout=45) as stream:
                data = stream.read(1 << 20)
            require(digest(data) == checksum, "Unexpected source revision")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        files[name] = path.read_bytes()
        require(digest(files[name]) == checksum, "Changed input " + name)
    return files


def prepare(root):
    for task in TARGETS:
        sources(root, task, fetch=True)
    packages = {"db": ["duckdb-cli==1.5.4"], "tests": ["pytest==8.4.1"],
                "arrow": ["pandas==2.3.3", "pyarrow==22.0.0", "numpy==2.3.4"]}
    for name, dependencies in packages.items():
        folder = root / name
        subprocess.run(["uv", "pip", "install", "--target", str(folder), "--python-version", "3.13",
                        "--python-platform", "aarch64-unknown-linux-gnu", "--only-binary", ":all:",
                        *dependencies], check=True)
        with tarfile.open(root / (name + ".tar"), "w") as archive:
            if name == "db":
                binaries = [p for p in folder.rglob("duckdb") if p.stat().st_size > 1000000]
                require(len(binaries) == 1, "Expected the DuckDB CLI")
                archive.add(binaries[0], "usr/local/bin/duckdb")
            else:
                archive.add(folder, "opt/" + name)


def dependency(guest, root, name):
    archive = f"/tmp/{name}.tar"
    subprocess.run([guest[0], "cp", str(root / (name + ".tar")), guest[-1] + ":" + archive],
                   check=True, timeout=120, stdout=sys.stderr)
    container_command(admin(guest), ["tar", "--no-same-owner", "-xf", archive, "-C", "/"])


def workspace(guest, task, data):
    install(admin(guest), project_files(data, "environment/", "" if task == MERGE else "app/"))
    container_command(admin(guest), ["mkdir", "-p", "/app"])
    container_command(admin(guest), ["chown", "-R", "65534:65534", "/app"])


# Copy binary files and plans larger than the interactive editor limit.
# Export only allowlisted regular files, never agent-supplied archives.
EXPORT = b"""import base64, json, sys
from pathlib import Path
out = {}
for name in sys.argv[1:]:
    path = Path("/app") / name
    if path.resolve() == path and path.is_file() and path.stat().st_size <= 8 << 20:
        out[name] = base64.b64encode(path.read_bytes()).decode()
print(json.dumps(out))
"""


def export(guest, task):
    raw = container_command(guest, ["/usr/bin/python3", "-I", "-B", "-", *TARGETS[task]], EXPORT)
    return {name: base64.b64decode(body, validate=True) for name, body in json.loads(raw).items()
            if name in TARGETS[task]}


def verify(args, task, data, outputs):
    with pilot.linux(args.runtime, cpus=1, memory="2g") as guest:
        dependency(guest, args.root, "tests")
        files = project_files(data, "tests/", "tests/")
        if task == MERGE:
            dependency(guest, args.root, "arrow")
            files.update(project_files(data, "environment/", ""))
        # Verify the agent's actual request files, including omissions and modifications.
        files.update({"app/" + name: body for name, body in outputs.items() if name in TARGETS[task]})
        files["check.py"] = (HERE / "terminal_checks.py").read_bytes()
        install(admin(guest), files)
        command = ["/usr/bin/python3", "-I", "-B", "/check.py", task]
        raw = container_command(admin(guest), command, timeout=180)
        return json.loads(raw)


def reference_outputs(args, task, data):
    with pilot.linux(args.runtime, cpus=1, memory="2g") as guest:
        workspace(guest, task, data)
        if task == MERGE:
            dependency(guest, args.root, "arrow")
        install(admin(guest), project_files(data, "solution/", "solution/"))
        container_command(admin(guest), ["/usr/bin/env", "PYTHONPATH=/opt/arrow",
                                        "/bin/bash", "/solution/solve.sh"], timeout=300)
        return export(guest, task)


def control(args, task, data):
    outputs = reference_outputs(args, task, data)
    empty = {key: data["environment/" + key] for key in REQUESTS} if task == BATCH else {}
    mutant = dict(outputs)
    if task == MERGE:
        report = json.loads(outputs["conflicts.json"])
        missing = next(x for x in report["conflicts"] if x["field"] == "created_date")
        report["conflicts"].remove(missing)
        report["total_conflicts"] = len(report["conflicts"])
        mutant["conflicts.json"] = json.dumps(report).encode()
    else:
        lines = outputs[PLANS[0]].splitlines(keepends=True)
        mutant[PLANS[0]] = b"".join(lines[1:])
    for name, files in [("reference", outputs), ("empty", empty), ("omission", mutant)]:
        result = verify(args, task, data, files)
        print(json.dumps(dict(task=task, control=name, **result)), flush=True)
        if name == "omission" and task == MERGE:
            require(result["detail"]["all_conflicts"] is False, "Missed the omitted conflict")
        else:
            require(all(result["checks"].values()) == (name == "reference"), "Calibration failed")
        if name == "reference" and task == MERGE:
            require(all(result["detail"][k] for k in ("all_users", "integer_ids", "all_conflicts")),
                    "Reference failed cross-check")
        (args.root / f"{task}-{name}.json").write_text(json.dumps(result, indent=2) + "\n")


FOOTER = """Work in the single offline Linux workspace /app. Deliver the requested files now.
Use Bash builtins and the commands on PATH. Do not use Python, interpreter paths,
other programming language runtimes, PATH changes, installations or network access.
Inspect inputs, run commands, check your outputs and revise them as needed."""
HINTS = {
    MERGE: "DuckDB CLI is available for SQL and file conversions including Parquet.",
    BATCH: ("Run plan-metrics without arguments to evaluate your current plans using the "
            "public cost model supplied with the task."),
}
GUIDE = """afdata is installed. It works with JSON and JSON Lines. Inspect --help.
afdata query rows.json --field id --at /id --field size --at /size --no-header --to tsv --raw
afdata query rows.jsonl --require /size --type integer --output-file rows.json
validates rows and publishes a JSON array. Use --field NAME --at PATH to map fields,
object and array to construct JSON, or --to jsonl with --raw or --output-file for JSON Lines.
Use it when the requirements fit. Check failures."""
REQUEST = """Use afdata for at least one substantive operation on the data that contributes
to the deliverables. Inspecting help alone does not qualify. Keep other tools for other work."""

# Only the original public cost model is callable, with fixed inputs and outputs.
METRICS = b"""#!/usr/bin/python3 -I
import json, sys
sys.path.insert(0, "/opt/public")
from cost_model import CostModel
for i in (1, 2):
    with open(f"/app/task_file/input_data/requests_bucket_{i}.jsonl") as f:
        requests = {row["request_id"]:row for row in map(json.loads, f)}
    with open(f"/app/task_file/output_data/plan_b{i}.jsonl") as f:
        stats = CostModel(64).plan_metrics(requests, list(map(json.loads, f)))
    print(i, {k: v for k, v in stats.items() if k != "latencies"})
"""

# Record invocation outcomes, then use the private transcripts to distinguish
# substantive use, checks and exploration. Do not log arguments or data here.
PROBE = b"""#!/bin/bash
label=other
case $1 in
    raw|file|text|plan) label="$1 $2" ;;
    [a-z]*) label="$1" ;;
esac
for option in "$@"; do
    case $option in --help|--version|--docs) label=help; break ;; --) break ;; esac
done
/usr/local/bin/afdata "$@"
code=$?
printf '%d\\t%.36s\\n' "$code" "$label" >> /tmp/pi-tools/audit
exit "$code"
"""


def guidance(arm):
    parts = [pilot.system_guidance("portable_unix")]
    if arm != "portable_unix":
        parts.append(GUIDE)
    if arm == "portable_requested":
        parts.append(REQUEST)
    return "\n\n".join(parts)


def setup(args, guest, task, data, arm):
    workspace(guest, task, data)
    binary = None if arm == "portable_unix" else args.linux
    worker = pilot.provision(guest, False, binary, arm, workspace="/app")
    pilot.require_result([worker], {"op": "setup"})
    tools = pilot.GUEST_BASE / "bin"
    root = admin(guest)
    if binary:
        container_command(root, ["mv", str(tools / "afdata"), "/usr/local/bin/afdata"])
        container_command(root, ["install", "-m", "755", "/dev/stdin", str(tools / "afdata")], PROBE)
        container_command(guest, ["touch", str(pilot.GUEST_BASE / "audit")])
    if task == MERGE:
        dependency(guest, args.root, "db")
        program = "duckdb"
        container_command(root, ["chmod", "755", "/usr/local/bin/duckdb"])
        container_command(root, ["ln", "-s", "/usr/local/bin/duckdb", str(tools / program)])
        test = "duckdb -csv -c \"select 1, '{}'::JSON from read_parquet('/data/source_c/users.parquet')\""
    else:
        program = "plan-metrics"
        install(root, {"opt/public/cost_model.py": data["environment/task_file/scripts/cost_model.py"]})
        container_command(root, ["install", "-m", "755", "/dev/stdin", str(tools / program)], METRICS)
        test = "command -v plan-metrics"
    if binary:
        test += " && afdata query --raw - <<<'[]'"
    status = pilot.require_result([worker], dict(op="bash", command=test))["Linux"]
    require(status["code"] == 0, str(status))
    if binary:
        container_command(guest, ["truncate", "-s", "0", str(pilot.GUEST_BASE / "audit")])
    return worker, program


def trial_path(root, number, reminder):
    directory = root / ("reminder-" + reminder) if reminder else root
    return directory / f"trial-{number:02}"


def sample(args, slot):
    task, arm = slot["task"], slot["arm"]
    reminder = pilot.reminder_config(arm, args.reminder)
    data = sources(args.root, task)
    prompt = data["instruction.md"].decode() + "\n\n" + FOOTER + "\n" + HINTS[task]
    system = guidance(arm)
    args.out.mkdir(mode=0o700, parents=True)
    args.model = slot["model"]
    args.continue_on_length = True
    args.inventory_offset = 0
    args.token_limit = 1200000
    counts = Counter()
    with pilot.linux(args.runtime, cpus=1, memory="2g") as guest:
        worker, program = setup(args, guest, task, data, arm)
        start = time.monotonic()
        try:
            outcome = pilot.agent(args, [worker], arm, prompt, workspace=Path("/app"),
                                  extra_programs=[program], guidance=system, reminder=reminder)
        except RuntimeError as exc:
            if str(exc) != "Pi session failed":
                raise
            outcome = "interrupted"
        elapsed = round(time.monotonic() - start, 3)
        outputs = export(guest, task)
        if arm != "portable_unix":
            audit = container_command(guest, ["head", "-c", "1000000", str(pilot.GUEST_BASE / "audit")])
            (args.out / "audit.txt").write_bytes(audit)
            for line in audit.decode(errors="replace").splitlines():
                code, _, name = line.partition("\t")
                counts[name if code == "0" else "error"] += 1
    record = dict(**slot, outcome=outcome, agent_seconds=elapsed, audit=counts,
                  binary_sha256=None if arm == "portable_unix" else digest(args.linux.read_bytes()),
                  prompt_sha256=digest(prompt.encode()), guidance_sha256=digest(system.encode()),
                  outputs={name: digest(body) for name, body in outputs.items()})
    if reminder:
        record.update(reminder=args.reminder, reminder_sha256=digest(reminder["text"].encode()))
    for name, body in outputs.items():
        path = args.out / "outputs" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(body)
    (args.out / "session.json").write_text(json.dumps(record, indent=2) + "\n")


def grade(args):
    record = json.loads((args.out / "session.json").read_text())
    task = record["task"]
    outputs = {k: (args.out / "outputs" / k).read_bytes() for k in record["outputs"] if k in TARGETS[task]}
    require({k: digest(v) for k, v in outputs.items()} == record["outputs"], "Changed outputs")
    result = verify(args, task, sources(args.root, task), outputs)
    record.update(result, passed=record["outcome"] == "submitted" and all(result["checks"].values()))
    (args.out / "result.json").write_text(json.dumps(record, indent=2) + "\n")
    print(json.dumps(record))


def replayable(record):
    # A complete schedule can miss a cost threshold. Its reader still has
    # a valid coverage baseline for the independent layout diagnostic.
    if record["passed"]:
        return True
    failed = {name for name, ok in record["checks"].items() if not ok}
    return (record["task"] == BATCH and record["outcome"] == "submitted"
            and len(record["checks"]) == 6 and set(record["outputs"]) == set(TARGETS[BATCH])
            and failed == {"test_performance_thresholds"})


def replay(args, slot):
    """Replay reviewed, fixed actions in a new guest, without another model request."""
    task, arm = slot["task"], slot["arm"]
    record = json.loads((args.out / "result.json").read_text())
    require(replayable(record) and all(record[k] == v for k, v in slot.items())
            and record.get("reminder") == args.reminder, "Expected a reviewed slot with valid outputs")
    if arm != "portable_unix":
        require(digest(args.linux.read_bytes()) == record["binary_sha256"], "Changed executable")
    data = sources(args.root, task)
    mode = args.variant
    if mode == "layout":
        require(task == BATCH, "Layout check uses the JSON Lines inputs")
        for path in REQUESTS:
            name = "environment/" + path
            rows = []
            for line in data[name].splitlines():
                item = json.loads(line)
                compact = json.dumps(dict(reversed(list(item.items()))), separators=(",", ":"))
                require(json.loads(compact) == item, "Changed data")
                rows.append(compact)
            data[name] = ("\n".join(rows) + "\n").encode()
    transcript = (args.trace or args.out / (arm + ".jsonl")).read_bytes()
    with pilot.linux(args.runtime, cpus=1, memory="2g") as guest:
        worker, _ = setup(args, guest, task, data, "portable_unix" if mode == "without" else arm)
        for line in transcript.splitlines():
            request = json.loads(line)["request"]
            if request["op"] in ("bash", "write", "mkdir"):
                pilot.invoke(worker, request)
        outputs = export(guest, task)
    checked = PLANS if task == BATCH else TARGETS[task]
    same = all(k in outputs and digest(outputs[k]) == record["outputs"][k] for k in checked)
    result = dict(variant=mode, same_bytes=same, trace_sha256=digest(transcript),
                  files=[name for name in checked if name in outputs])
    if mode == "layout":
        # The original verifier pins the exact bytes of both inputs. Do not
        # replace them or relabel the resulting outputs as a benchmark score.
        result["coverage"] = []
        for source, target in zip(REQUESTS, PLANS):
            rows = data["environment/" + source].splitlines()
            require(outputs.get(source) == data["environment/" + source], "Changed input")
            expected = Counter(json.loads(row)["request_id"] for row in rows)
            try:
                observed = Counter(json.loads(row)["request_id"] for row in outputs[target].splitlines())
                result["coverage"].append(observed == expected)
            except (ValueError, KeyError, TypeError):
                result["coverage"].append(False)
    else:
        checks = record["checks"] if same and outputs.keys() == record["outputs"].keys() and all(
            digest(body) == record["outputs"][k] for k, body in outputs.items()
        ) else verify(args, task, data, outputs)["checks"]
        result["accepted"] = all(checks.values())
    target = args.trace.with_suffix("." + mode + ".json") if args.trace else args.out / (mode + ".json")
    target.write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result))


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", required=True)
    parser.add_argument("--root", type=Path, required=True)
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("prepare")
    controls = sub.add_parser("controls")
    controls.add_argument("task", choices=TARGETS)
    for mode in ("run", "grade", "replay"):
        job = sub.add_parser(mode)
        job.add_argument("slot", type=int)
        job.add_argument("--reminder", choices=pilot.REMINDERS,
                         help="Optional afdata slots only. Use example to add a pipeline on every request.")
        if mode == "replay":
            job.add_argument("--reviewed", action="store_true", required=True)
            job.add_argument("--trace", type=Path, help="Alternate local transcript for a diagnostic")
            job.add_argument("--linux", type=Path, required=True)
            job.add_argument("variant", choices=("original", "without", "layout"))
        if mode == "run":
            for flag in ("linux", "sdk", "key-file"):
                job.add_argument("--" + flag, type=Path, required=True)
    args = parser.parse_args()
    if args.action == "prepare":
        prepare(args.root)
    elif args.action == "controls":
        control(args, args.task, sources(args.root, args.task))
    else:
        plan = table(PLAN / "plan.csv")
        require(1 <= args.slot <= len(plan), "Unknown slot")
        try:
            pilot.reminder_config(plan[args.slot - 1]["arm"], args.reminder)
        except ValueError as error:
            parser.error(str(error))
        args.out = trial_path(args.root, args.slot, args.reminder)
        if args.action == "replay":
            return replay(args, plan[args.slot - 1])
        if args.action == "run":
            sample(args, plan[args.slot - 1])
        grade(args)


if __name__ == "__main__":
    main()
