"""Check the public receipts or export them from private Pi session logs."""

import argparse
from collections import Counter
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from discovery import digest, require, rows
from pilot import REMINDERS, inventory, reminder_config
from profiles import STUDY_ARMS
from study import table
from terminal_tasks import BATCH, MERGE, PLAN, TARGETS, guidance, replayable, trial_path


def assignments(reminders):
    plan = table(PLAN / "plan.csv")
    expected = {(task, slot["model"], arm) for task in TARGETS for slot in plan for arm in STUDY_ARMS}
    actual = {(s["task"], s["model"], s["arm"]) for s in plan}
    require(expected == actual and len(expected) == len(plan), "Unbalanced plan")
    for mode in REMINDERS if reminders else (None,):
        for i, slot in enumerate(plan, 1):
            if reminders and slot["arm"] != "portable_afdata":
                continue
            # The extra example addresses row alignment in JSON Lines.
            if mode == "example" and slot["task"] != BATCH:
                continue
            yield i, slot, mode


def collect(root, reminders=False):
    for i, slot, mode in assignments(reminders):
        folder = trial_path(root, i, mode)
        record = json.loads((folder / "result.json").read_text())
        events = list(rows(folder.with_suffix(".log")))
        turns = [r for r in events if "stopReason" in r]
        requests = [r for r in events if "reminded" in r]
        if mode:
            require([r["requests"] for r in requests] == list(range(1, len(turns) + 1)),
                    "Expected one payload per Pi turn")
            record["reminded"] = [r["reminded"] for r in requests]
        else:
            require(not requests, "Unexpected reminders")
        require(turns and all(r["model"] == slot["model"] and r["provider"] == "openrouter"
                              for r in turns), "Unexpected provider or model")
        arm = slot["arm"]
        programs = inventory(arm) + ["duckdb" if slot["task"] == MERGE else "plan-metrics"]
        require([r["programs"] for r in events if "programs" in r] == [programs]
                and [r["visible"] for r in events if "visible" in r] == [[]], "Unexpected tools")
        system = (folder / (arm + "-system.txt")).read_text()
        require(system.count(guidance(arm)) == 1 and "afdata" not in system.replace(guidance(arm), "").lower(),
                "Unexpected system guidance")
        record.update(turns=len(turns), tools=sum("tool" in r and "calls" in r for r in events),
                      tokens=turns[-1]["tokens"], stop=turns[-1]["stopReason"])
        record["trace_sha256"] = digest((folder / (arm + ".jsonl")).read_bytes())
        for variant in ("original", "without", "layout"):
            path = folder / (variant + ".json")
            if path.is_file():
                replay = json.loads(path.read_text())
                require(replay.pop("trace_sha256") == record["trace_sha256"] and
                        replay.pop("variant") == variant, "Replay changed")
                record[variant] = replay
        yield record


# The published receipts bind the original prompts, even after the CLI evolves.
PUBLISHED_GUIDE = """afdata is installed. It works with JSON and JSON Lines. Inspect --help.
afdata raw values rows.json --each '' /id /size prints scalar fields on separate lines.
afdata raw collect --from-jsonl rows.jsonl --require /size --type integer --output-file rows.json
validates rows and publishes a JSON array. Use --from-json for an array, --field NAME --at PATH
to map fields, raw object and raw array to construct JSON, or save to write JSON Lines.
Use it when the requirements fit. Check failures."""
PUBLISHED_EXAMPLE = ("For single-line scalar fields without tabs, keep one row per record with "
           "one dash per field. For example\nset -o pipefail\n"
           "afdata raw values rows.jsonl --each '' /id /size | paste - -")


def check(records, reviews, reminders=False, published=True):
    from terminal_tasks import GUIDE
    from pilot import EXAMPLE
    plan = list(assignments(reminders))
    require(len(plan) == len(records) == len(reviews), "Missing or extra trial")
    prompts, binaries = {}, set()
    totals = Counter()
    for (i, slot, mode), record, review in zip(plan, records, reviews):
        task, arm = slot["task"], slot["arm"]
        require(all(record[k] == v for k, v in slot.items()) and review["slot"] == str(i),
                "Trial order changed")
        require(record.get("reminder") == review.get("reminder") == mode, "Wrong reminder group")
        config = reminder_config(arm, mode)
        if config:
            require(record["reminder_sha256"] == digest((config["text"].replace(EXAMPLE, PUBLISHED_EXAMPLE) if published else config["text"]).encode()), "Reminder text changed")
            flags = record["reminded"]
            require(len(flags) == record["turns"] and
                    all(flag is (n == 0 or config["frequency"] == "each") for n, flag in enumerate(flags)),
                    "Wrong reminder schedule")
            totals[task, mode, "reminders"] += sum(flags)
            totals[task, mode, "requests"] += len(flags)
            totals[task, mode, "tokens"] += record["tokens"]
        else:
            require("reminded" not in record and "reminder_sha256" not in record, "Unexpected reminders")
        require(record["guidance_sha256"] == digest((guidance(arm).replace(GUIDE, PUBLISHED_GUIDE) if published else guidance(arm)).encode()), "Guidance changed")
        require(prompts.setdefault(task, record["prompt_sha256"]) == record["prompt_sha256"],
                "User instructions changed across arms")
        available = arm != "portable_unix"
        require(bool(record["binary_sha256"]) == available, "Unexpected CLI")
        if available:
            binaries.add(record["binary_sha256"])
        checks = record["checks"]
        require(len(checks) == (6 if task == BATCH else 3) and all(type(x) is bool for x in checks.values()),
                "Missing or invalid test result")
        submitted = record["outcome"] == "submitted"
        require(record["turns"] > 0 and record["tokens"] > 0 and (not submitted or record["stop"] == "stop"),
                "Invalid session counters")
        require(record["passed"] == (submitted and all(checks.values())), "Incorrect verdict")
        if record["passed"]:
            require(set(record["outputs"]) == set(TARGETS[task]), "Missing file for pass")
        use = review["use"]
        require(use in ("none", "check", "transform") and review["python"] in ("0", "1"),
                "Invalid trace review")
        if use != "none":
            require(available and any(n > 0 for k, n in record["audit"].items() if k not in ("error", "help")),
                    "No successful CLI operation")
        if "without" in record or "layout" in record:
            require("original" in record and replayable(record) and
                    record["original"]["accepted"] == all(checks.values()), "Replay lacks a control")
        ok = record["passed"] and review["python"] == "0"
        if mode and review["python"] == "0" and replayable(record):
            require(record.get("original", {}).get("same_bytes"), "Expected byte-identical control")
            require(type(record.get("without", {}).get("accepted")) is bool, "Missing removal replay")
            totals[task, mode, "lost_without"] += int(ok and not record["without"]["accepted"])
            if task == BATCH:
                layout = record.get("layout", {})
                coverage = layout.get("coverage", [])
                require(type(layout.get("same_bytes")) is bool and len(coverage) == 2 and
                        all(type(c) is bool for c in coverage),
                        "Missing layout replay")
                require(not layout["same_bytes"] or all(coverage), "Inconsistent layout coverage")
                totals[task, mode, "layouts"] += 1
                totals[task, mode, "both_covered"] += int(all(coverage))
                totals[task, mode, "same_plans"] += int(layout["same_bytes"])
        group = mode or arm
        totals[task, group, "uses"] += int(use != "none")
        totals[task, group, "fed_output"] += int(use == "transform")
        totals[task, group, "pass"] += int(ok)
        totals[task, group, "transform"] += int(ok and use == "transform")
        totals[task, group, "total"] += 1
    require(len(binaries) == 1, "Unmatched executables")
    for task in TARGETS:
        metrics = ["total", "pass", "uses", "fed_output", "transform"]
        if reminders:
            metrics.extend(("lost_without", "reminders", "requests", "tokens"))
            if task == BATCH:
                metrics.extend(("layouts", "both_covered", "same_plans"))
        for group in REMINDERS if reminders else STUDY_ARMS:
            if totals[task, group, "total"]:
                print(task, group, {k: totals[task, group, k] for k in metrics})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--export", type=Path, help="Private runs directory")
    parser.add_argument("--reminders", action="store_true", help="Use the separate frequency comparison")
    args = parser.parse_args()
    folder = PLAN / "reminders" if args.reminders else PLAN
    path = folder / "results.jsonl"
    if args.export:
        records = list(collect(args.export, args.reminders))
    else:
        records = [json.loads(line) for line in path.read_text().splitlines()]
    check(records, table(folder / "review.csv"), args.reminders, published=not args.export)
    if args.export:
        with path.open("x") as f:
            for record in records:
                print(json.dumps(record, separators=(",", ":")), file=f)


if __name__ == "__main__":
    main()
