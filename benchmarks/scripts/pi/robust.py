"""One fresh agent per task and treatment. Only the controller has a model credential."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal, InvalidOperation
import fcntl
import hashlib
import json
import os
from pathlib import Path
import random
import subprocess
import sys
import tempfile
from threading import Event
import time

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
import pilot
import run
import terminal_tasks as terminal
import transfer
from exercises import input_rules, public_payload
from discovery import rows
from robust_cases import TASKS

CONDITIONS = ("unix", "skill", "remind")
EXTERNAL = ("adoption", "logs", terminal.MERGE, terminal.BATCH)
LEGACY_LIMITS = dict(max_output_tokens=8192, token_limit=1_200_000, turn_limit=100,
                     call_limit=120, timeout_seconds=600)
DEFAULT_LIMITS = dict(max_output_tokens=65_536, token_limit=12_000_000, turn_limit=256,
                      call_limit=300, timeout_seconds=1800)
DEFAULT_MODEL = pilot.DEFAULT_MODEL
INSTRUCTIONS = """Work autonomously in the disposable Linux workspace. Write solution.sh.
A fresh Bash starts on each tool call. Test it with /bin/bash solution.sh ROOT [ARGS...]
from outside the test directory. It must also work on macOS Bash 3.2.
Inspect results and revise as needed. You may run commands, use help and create examples.
Only solution.sh is submitted. Your final message submits it. If a public check fails
you get up to ten repair rounds in this same session. Hidden tests never give feedback.
The grader may change valid input layouts. Do not hardcode examples. Keep your final message short."""
EXTERNAL_SCRIPT = """Also write the complete reproducible solution as solution.sh in the
working directory, with no arguments. Only this one Bash file will be submitted. It will be
run with /bin/bash solution.sh in a fresh copy of the original workspace, without your scratch
files. Include all SQL and any generated helpers in that file. Run it yourself before submitting.
You may inspect results and revise autonomously. Your final message submits it. Up to ten repairs
are available for missing scripts or failed public execution. No hidden test feedback.
Do not assume a particular JSON layout or key order. Keep your final message short."""


def sha(data):
    return hashlib.sha256(data).hexdigest()


def save(path, value):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(value, sort_keys=True, ensure_ascii=False, indent=2) + "\n", encoding="utf8")
    tmp.replace(path)


def completed_session(folder):
    """Keep output truncation distinct from a transport fault or a still running Pi."""
    record = json.loads((folder / "session.json").read_bytes())
    if record.get("outcome") in ("budget", "submitted", "length"):
        return record
    if "seconds" in record:
        log = folder.with_suffix(".log")
        turns = [event for event in rows(log) if "stopReason" in event]
        if turns and turns[-1]["stopReason"] == "length" and (
                "Error: No final submission: length" in log.read_text(errors="replace").splitlines()):
            return dict(record, outcome="length")
    raise ValueError(f"Unfinished or interrupted session {folder.name}")


def study_limits(record=None, **requested):
    """Freeze independent limits once. Missing historical fields have fixed meanings."""
    limits = DEFAULT_LIMITS.copy() if record is None else {
        name: record.get(name, default) for name, default in LEGACY_LIMITS.items()}
    for name, value in requested.items():
        if value is None:
            continue
        if name not in limits or (record is not None and value != limits[name]):
            raise ValueError(f"{name} differs from the frozen plan. Prepare a new directory.")
        limits[name] = value
    for name, value in limits.items():
        if type(value) is not int or not 0 < value < 2**53:
            raise ValueError(f"{name} must be a positive safe integer")
    if limits["max_output_tokens"] >= 262_144:
        raise ValueError("Reply limit must be below the Pi context window")
    if limits["timeout_seconds"] * 1000 > 2**31 - 1:
        raise ValueError("Session duration exceeds the Node.js timer range")
    return limits


def should_sample(folder, model, slot, resume, limits=LEGACY_LIMITS):
    """A repeat is allowed only for a recorded provider error. Keep the failed receipt."""
    log = folder.with_suffix(".log")
    if not folder.exists() and not log.exists():
        return True
    if not resume:
        raise FileExistsError(folder)
    record = json.loads((folder / "session.json").read_bytes())
    if (record.get("model") != model or study_limits(record) != limits
            or any(record.get(k) != v for k, v in slot.items())):
        raise ValueError(f"Changed session identity {folder.name}")
    try:
        completed_session(folder)
        return False
    except ValueError:
        turns = [event for event in rows(log) if "stopReason" in event]
        lines = log.read_text(errors="replace").splitlines()
        if not turns or "seconds" not in record:
            raise
        provider_error = turns[-1]["stopReason"] == "error" and "RuntimeError: Pi session failed" in lines
        if not provider_error:
            # A delayed receipt may interrupt a live session after its last
            # charge. Only archive after the receipt is available offline.
            if ("spend" not in record or not lines[-1].startswith("urllib.error.HTTPError:")
                    or not turns[-1].get("responseId")
                    or sum("spend" in e for e in rows(log)) != len(turns) - 1):
                raise
            from robust_costs import receipt_reader
            receipt_reader(folder.parent, None)(turns[-1]["responseId"], turns[-1])
    archive = folder.parent / "interrupted"
    archive.mkdir(exist_ok=True)
    attempt = Path(tempfile.mkdtemp(dir=archive))
    folder.rename(attempt / folder.name)
    log.rename(attempt / log.name)
    return True


def usd_budget(amount):
    try:
        value = Decimal(amount)
    except (TypeError, InvalidOperation) as exc:
        raise ValueError("Invalid USD budget") from exc
    if not value.is_finite() or value <= 0:
        raise ValueError("Expected a positive USD budget")
    return str(value)


def registered_provider(model, study=None):
    """An explicit JSON null leaves routing to OpenRouter. Older plans use the pinned registry."""
    explicit = study is not None and "providers" in study
    if explicit:
        policy = study["providers"]
    else:
        policy = json.loads((HERE.parent / "portable" / "agent-cost" / "providers.json").read_bytes())
    if not isinstance(policy, dict) or model not in policy:
        raise ValueError(f"No registered OpenRouter provider for {model}")
    provider = policy[model]
    if explicit and provider is None:
        return None
    if not isinstance(provider, str) or not provider.strip() or provider != provider.strip():
        raise ValueError(f"Invalid OpenRouter provider for {model}")
    return provider


def cohort(study, model):
    """Validate the task order and require exactly one cohort per model."""
    def names(items):
        return (bool(items) and all(isinstance(s, str) and s.strip() for s in items)
                and len(set(items)) == len(items))

    if (not isinstance(study, dict) or set(study) - {"providers"} != {"tasks", "cohorts"}
            or not isinstance(study["tasks"], list) or not names(study["tasks"])
            or set(study["tasks"]) != set(TASKS).union(EXTERNAL)
            or not isinstance(study["cohorts"], dict)):
        raise ValueError("Study must list every task exactly once and define its cohorts")
    assignments = {}
    for group in study["cohorts"].values():
        if (not isinstance(group, dict) or set(group) != {"conditions", "models", "slot_budget_usd"}
                or not isinstance(group["models"], dict) or not names(group["models"])
                or not names(group["models"].values())
                or not isinstance(group["conditions"], list) or not names(group["conditions"])
                or len(group["conditions"]) < 2 or group["conditions"][0] != "unix"
                or (group["conditions"] != ["unix", "required"] and not set(group["conditions"]) <= set(CONDITIONS))
                or not isinstance(group["slot_budget_usd"], str)):
            raise ValueError("Invalid study cohort")
        usd_budget(group["slot_budget_usd"])
        for name in group["models"]:
            if name in assignments:
                raise ValueError("Model appears in multiple cohorts")
            assignments[name] = group
    if "providers" in study:
        if not isinstance(study["providers"], dict) or study["providers"].keys() != assignments.keys():
            raise ValueError("Register an explicit route for every study model")
        for name in assignments:
            registered_provider(name, study)
    if model not in assignments:
        raise ValueError("Model is not registered in this study")
    return assignments[model]


def conditions_for(frozen):
    if "study" not in frozen:
        return CONDITIONS
    group = cohort(frozen["study"], frozen["model"])
    if usd_budget(group["slot_budget_usd"]) != frozen.get("slot_budget_usd"):
        raise ValueError("Budget differs from study")
    return tuple(group["conditions"])


def plan(tasks=None, conditions=CONDITIONS):
    if tasks is None:
        tasks = sorted(TASKS)
        random.Random(20261229).shuffle(tasks)
        for index, task in enumerate(EXTERNAL):
            tasks.insert(index * 10 + 3, task)
    width = len(conditions)
    for i, task in enumerate(tasks):
        for j in range(width):
            yield dict(slot=i * width + j + 1, condition=conditions[(i + j) % width], task=task,
                       dataset="external" if task in EXTERNAL else "table" if task in ("tsv_edit", "csv_report") else "legacy")


def funding(frozen, amount=None, tasks=None):
    """New monetary studies use the same deterministic prefix in all conditions."""
    if frozen is not None:
        if amount is not None or tasks is not None:
            raise ValueError("Set the slot budget and task count on prepare only")
        conditions = conditions_for(frozen)
        amount = frozen.get("slot_budget_usd")
        if amount is not None:
            tasks, extra = divmod(len(frozen["slots"]), len(conditions))
            if extra or frozen["repairs"] is not None:
                raise ValueError("Invalid monetary plan")
            if "study" in frozen and tasks != len(frozen["study"]["tasks"]):
                raise ValueError("Study plans must retain all tasks. Limit sampling with --last.")
    count = len(TASKS) + len(EXTERNAL)
    if amount is None:
        if tasks is not None:
            raise ValueError("--task-count requires --slot-budget-usd")
        return None, count
    if tasks is not None and not 1 <= tasks <= count:
        raise ValueError("Invalid task count")
    return usd_budget(amount), tasks or count


def planned_slots(frozen):
    """Derive the expected sequence independently of the recorded prompt hashes."""
    _, count = funding(frozen)
    arms = conditions_for(frozen)
    return list(plan(frozen.get("study", {}).get("tasks"), arms))[:count * len(arms)]


def funded_prompt(prompt):
    return prompt.replace("you get up to ten repair rounds in this same session.",
                          "you can repair in this session while the inference budget lasts.").replace(
        "Up to ten repairs\nare available for missing scripts or failed public execution.",
        "Repair missing scripts or failed public execution while the inference budget lasts.")


def prompts_for(args, task):
    """Return the reference task and the complete prompt shown to each agent."""
    if task in EXTERNAL:
        data = (terminal.sources(args.root, task) if task in terminal.TARGETS else transfer.read_inputs(args, task))
        footer = (terminal.FOOTER + "\n" + terminal.HINTS[task] if task in terminal.TARGETS else transfer.FOOTER)
        base = prompt = data["instruction.md"].decode() + "\n\n" + footer + "\n\n" + EXTERNAL_SCRIPT
    else:
        run.TASKS[task] = TASKS[task]
        question = run.prompt(task, "bash", "portable_unix").replace(" Return code only.", "").replace(
            " Return Bash source only.", "")
        base = "\n\n".join((question, INSTRUCTIONS))
        prompt = "\n\n".join((question, input_rules(task), INSTRUCTIONS))
    if "afdata" in prompt.lower():
        raise ValueError("Task leaks treatment: " + task)
    if getattr(args, "platforms", None) == ("linux",):
        prompt = prompt.replace("Bash 3.2 with builtins", "Linux Bash with builtins").replace(
            " It must also work on macOS Bash 3.2.", "")
    return base, funded_prompt(prompt) if args.slot_budget_usd else prompt


def setup(args, guest, arm, task):
    binary = None if arm == "portable_unix" else args.linux
    if task in terminal.TARGETS:
        worker, tool = terminal.setup(args, guest, task, terminal.sources(args.root, task), arm)
        return worker, Path("/app"), [tool]
    if task in transfer.PATHS:
        worker, tools = transfer.prepare(guest, arm, binary, task, transfer.read_inputs(args, task))
        return worker, Path(transfer.PATHS[task]), tools
    worker = pilot.provision(guest, False, binary, arm)
    seen = pilot.require_result([worker], {"op": "setup"})["Linux"]
    if seen["code"] or set(seen["text"].split()[1:]) != set(pilot.inventory(arm)):
        raise RuntimeError("Unexpected PATH")
    return worker, pilot.GUEST_WORK, []


def visible_check(args, guest, workspace, task, arm, source):
    if task in EXTERNAL:
        # Replay from a clean project. Never expose the upstream tests to Pi.
        with pilot.linux(args.runtime, cpus=1, memory="2g") as fresh:
            worker, _, _ = setup(args, fresh, arm, task)
            pilot.require_result([worker], dict(op="write", path="solution.sh", content=source))
            result = pilot.require_result([worker], dict(op="bash", command="/bin/bash solution.sh"))["Linux"]
            if result["code"]:
                return "On a fresh workspace the script exited %s. Output:\n%s" % (
                    result["code"], result["text"][-650:])
        return None
    command = ["/bin/sh", "-c", 'cd "$1" && exec /usr/bin/python3 -I -B -c "$2"', "check",
               str(workspace), (HERE / "visible.py").read_text()]
    failures = json.loads(transfer.container_command(guest, command, json.dumps(public_payload(task)).encode()))
    if failures:
        return ("Fresh public examples follow. Null writes means rejection without changes. "
                "An empty writes object means success without changes. "
                "The repeat uses the same directory as the first call.\n" + json.dumps(failures)[:3200])
    return None


def run_slot(args, row):
    task = row["task"]
    is_skill = row["condition"] != "unix"
    arm = "portable_afdata" if is_skill else "portable_unix"
    reminder = pilot.reminder_config(arm, "each" if row["condition"] == "remind" else None)
    _, prompt = prompts_for(args, task)
    meter = None
    if args.slot_budget_usd:
        from robust_costs import Spend, receipt_reader
        meter = Spend(args.slot_budget_usd, len(args.slots),
                      receipt_reader(args.out.parent, args.key_file))
        meter.restore(args.out.parent, row["slot"])
    args.out.mkdir(mode=0o700)
    (args.out / "prompt.txt").write_text(prompt, encoding="utf8")
    record = dict(row, model=args.model, **args.limits, prompt_sha256=sha(prompt.encode()),
                  max_repairs=None if meter else 10, reviews=[], binary_sha256=sha(args.linux.read_bytes()) if is_skill else None)
    if args.study is not None:
        record["upstream"] = args.upstream
    save(args.out / "session.json", record)
    with pilot.linux(args.runtime, cpus=1, memory="2g") as guest:
        worker, workspace, extra = setup(args, guest, arm, task)

        def read():
            return pilot.invoke(worker, dict(op="read", path="solution.sh")).get("result", "")

        def review(number):
            source = read()
            if source:
                (args.out / f"draft-{number}.sh").write_bytes(source.encode())
                failure = visible_check(args, guest, workspace, task, arm, source)
            else:
                failure = "No solution.sh found. Save a complete standalone Bash script under 65536 bytes."
            record["reviews"].append(dict(number=number, passed=failure is None,
                                           sha256=sha(source.encode()), bytes=len(source.encode())))
            save(args.out / "session.json", record)
            return failure

        start = time.monotonic()
        try:
            record["outcome"] = pilot.agent(args, [worker], arm, prompt, workspace=workspace,
                extra_programs=extra, guidance=pilot.system_guidance("portable_unix"), reminder=reminder,
                live_skill=is_skill, review=review, meter=meter)
        finally:
            record["seconds"] = round(time.monotonic() - start, 2)
            if meter:
                record["spend"] = meter.status()
            source = read()
            if source:
                (args.out / "solution.sh").write_bytes(source.encode())
                record.update(script_sha256=sha(source.encode()), script_bytes=len(source.encode()),
                              lines=len(source.encode().splitlines()))
            save(args.out / "session.json", record)

    if meter:
        meter.reconcile()


def freeze_slot(args, slot):
    task = slot["task"]
    base, prompt = prompts_for(args, task)
    item = dict(slot, prompt_sha256=sha(prompt.encode()))
    if task not in EXTERNAL:
        item["public_sha256"] = sha(json.dumps(public_payload(task), sort_keys=True).encode())
    if base != prompt:
        item["base_prompt_sha256"] = sha(base.encode())
    return item


def calibration(args, frozen):
    """A separate build needs successful reference replays from both guests."""
    from robust_results import check_controls, load, records, require, slim_record
    if args.controls is not None:
        if frozen is not None or not args.study:
            raise ValueError("--controls is for preparation of a new registered study")
        refs = []
        for path in args.controls:
            for row in records(path):
                if "cases" in row:
                    require(row["model"] == "control" and row["arm"] == "portable_afdata"
                            and not row.get("execution_mode"), "Expected portable controls")
                    row = slim_record(row)
                refs.append(row)
    elif frozen is not None and "calibration" in frozen:
        refs = frozen["calibration"]["references"]
    else:
        return None
    group = cohort(args.study, args.model)
    binaries = {s: sha(getattr(args, s).read_bytes()) for s in getattr(args, "platforms", ("linux", "mac"))}
    check_controls(refs, binaries, getattr(args, "platforms", ("linux", "mac")))
    pi = args.sdk / "node_modules/@earendil-works/pi-coding-agent/package.json"
    return dict(references=refs, providers={m: registered_provider(m, args.study) for m in group["models"]},
                pi=load(pi)["version"], sdk_lock_sha256=sha((args.sdk / "package-lock.json").read_bytes()))


def freeze(args):
    items = [freeze_slot(args, slot) for slot in args.slots]
    policy = dict(repairs=None, slot_budget_usd=args.slot_budget_usd) if args.slot_budget_usd else dict(repairs=10)
    if args.study is not None:
        policy["study"] = args.study
    if args.calibration is not None:
        policy["calibration"] = args.calibration
    return dict(slots=items, model=args.model, **policy, **args.limits,
                reminder=pilot.REMINDER, guidance=pilot.system_guidance("portable_unix"),
                binaries={s: sha(getattr(args, s).read_bytes()) for s in getattr(args, "platforms", ("linux", "mac"))},
                skill={("skills/agent-first-data/" + p.relative_to(args.skill).as_posix()): sha(p.read_bytes())
                       for p in sorted(args.skill.rglob("*")) if p.is_file()})


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("prepare", "verify", "sample", "one"))
    parser.add_argument("--runtime", required=True)
    for name in ("sdk", "linux", "mac", "out", "inputs", "root", "key-file"):
        parser.add_argument("--" + name, type=Path, required=name != "key-file")
    parser.add_argument("--first", type=int, default=1)
    parser.add_argument("--last", type=int)
    parser.add_argument("--workers", type=int)
    parser.add_argument("--slot-budget-usd", help="USD per task and treatment, settled after each model reply")
    parser.add_argument("--task-count", type=int, help="Use a prefix for a standalone monetary plan")
    parser.add_argument("--study", type=Path, help="Prepare a full study from a registered model and task list")
    parser.add_argument("--skill", type=Path, default=run.ROOT / "skills/agent-first-data",
                        help="Skill directory matching the selected executable")
    parser.add_argument("--controls", type=Path, nargs="+", help="Full portable reference replays for this build")
    parser.add_argument("--model", default=DEFAULT_MODEL, help="Exact OpenRouter model ID for this study")
    for name, default in DEFAULT_LIMITS.items():
        scope = "per reply" if name == "max_output_tokens" else "per session"
        parser.add_argument("--" + name.replace("_", "-"), type=int,
                            help=f"{default} {scope} for new plans. Sampling inherits the frozen value.")
    parser.add_argument("--resume", action="store_true", help="Skip completed slots and archive interrupted provider calls")
    args = parser.parse_args()
    args.inventory_offset, args.continue_on_length = 0, True
    directory = args.out.parent if args.action == "one" else args.out
    frozen = None if args.action == "prepare" else json.loads((directory / "plan.json").read_bytes())
    try:
        if args.study is not None:
            if frozen is not None or args.slot_budget_usd is not None or args.task_count is not None:
                parser.error("--study supplies the budget and tasks at prepare time. Use --last when sampling.")
            args.study = json.loads(args.study.read_bytes())
            args.slot_budget_usd = cohort(args.study, args.model)["slot_budget_usd"]
        elif frozen is not None:
            args.study = frozen.get("study")
        args.slot_budget_usd, args.task_count = funding(frozen, args.slot_budget_usd, args.task_count)
        arms = CONDITIONS if args.study is None else cohort(args.study, args.model)["conditions"]
        if "required" in arms:
            parser.error("The required arm runs only through benchmarks/scripts/run.sh")
        if frozen is None:
            order = args.study["tasks"] if args.study is not None else None
            args.slots = list(plan(order, arms))[:args.task_count * len(arms)]
        else:
            args.slots = planned_slots(frozen)
        if args.slot_budget_usd and any(v is not None for v in (args.token_limit, args.call_limit, args.turn_limit)):
            parser.error("Monetary plans use spend instead of session turn, call or token limits")
        args.limits = study_limits(frozen, **{k: getattr(args, k) for k in DEFAULT_LIMITS})
        vars(args).update(args.limits)
        args.calibration = calibration(args, frozen)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    route = directory / "upstream.json"
    args.upstream = None
    if args.study is not None:
        args.upstream = registered_provider(args.model, args.study)
        if frozen is not None:
            policy = json.loads(route.read_bytes())
            if (policy["model"] != args.model or policy["provider"] != args.upstream
                    or not 1 <= policy["first"] <= args.first
                    or (args.calibration and policy["first"] != 1)):
                parser.error("Upstream policy mismatch or slot outside its range")
    size = len(args.slots)
    if args.last is None:
        args.last = size
    if args.workers is None:
        args.workers = 1 if args.slot_budget_usd else 6
    if not 1 <= args.first <= args.last <= size or args.workers <= 0:
        parser.error("Invalid slot range or worker count")
    if args.slot_budget_usd and args.workers != 1:
        parser.error("A shared model budget requires serial sampling within that model")
    if args.action == "prepare":
        args.out.mkdir(parents=True)
        if args.study is not None:
            save(route, dict(model=args.model, first=1, provider=args.upstream))
        for condition in arms:
            arm = "portable_unix" if condition == "unix" else "portable_afdata"
            pilot.agent(args, [], arm, None, live_skill=condition != "unix",
                        guidance=pilot.system_guidance("portable_unix"),
                        reminder=pilot.reminder_config(arm, "each" if condition == "remind" else None))
        save(args.out / "plan.json", freeze(args))
        return
    if dict(frozen, **args.limits) != freeze(args):
        raise ValueError("Plan or inputs changed")
    if args.action == "verify":
        print(f"{args.model} inputs verified for {size} slots")
        return
    if not args.key_file or not args.key_file.is_file():
        parser.error("Paid sampling requires a private key file")
    if args.slot_budget_usd and args.action == "sample":
        from robust_costs import check_inference_key
        try:
            check_inference_key(args.key_file)
        except (OSError, ValueError) as error:
            parser.error(f"OpenRouter key check failed before sampling: {error}")
    if args.action == "one":
        row = frozen["slots"][args.first - 1]
        if args.slot_budget_usd:
            if args.out.name != f"slot-{args.first:03d}":
                parser.error("Expected the frozen slot directory")
            with (directory / "plan.json").open("rb") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                run_slot(args, row)
        else:
            run_slot(args, row)
        return
    halted = Event()

    def launch(row):
        if halted.is_set():
            return 1
        number = row["slot"]
        path = args.out / f"slot-{number:03d}"
        if not should_sample(path, args.model, row, args.resume, args.limits):
            return 0
        log_path = path.with_suffix(".log")
        command = [sys.executable, "-I", "-B", __file__, "--runtime", args.runtime, "one",
                   "--first", str(number), "--out", str(path), "--model", args.model]
        for name in ("sdk", "linux", "mac", "inputs", "root", "skill", "key_file"):
            command.extend(["--" + name.replace("_", "-"), str(getattr(args, name))])
        with log_path.open("xb") as log:
            status = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT).returncode
        if status:
            try:
                completed_session(path)
            except (ValueError, OSError):
                # Drain active guests but don't spend requests on a broken route.
                halted.set()
            else:
                status = 0
        print(json.dumps(dict(**row, exit_code=status)), flush=True)
        return status
    selected = [row for row in frozen["slots"] if args.first <= row["slot"] <= args.last]
    with ThreadPoolExecutor(args.workers) as pool:
        sys.exit(int(any(list(pool.map(launch, selected)))))


if __name__ == "__main__":
    main()
