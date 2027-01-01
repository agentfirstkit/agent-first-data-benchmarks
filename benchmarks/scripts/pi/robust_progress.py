"""Compute a checkpoint from immutable model plans, receipts and graded batches."""

import argparse
from collections import Counter
import csv
from decimal import Decimal
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from robust import EXTERNAL, cohort, completed_session, planned_slots, registered_provider, study_limits
from robust_results import (platforms, STUDY, check_controls, checked_score, clean_results, export_session,
                            indexed, load, records, require)
from robust_review import aligned_plans


def progress(directory, grades):
    frozen = load(directory / "plan.json")
    # Reference scripts are graded without inference. Model and inference
    # limits may differ from the study that supplied these controls.
    control = load(STUDY / "plan.json")
    limits = study_limits(frozen)
    # Match reference inputs before study-wide wording and budget instructions.
    # export_session separately checks the exact prompt seen by each model.
    source = dict(frozen, model=control["model"], slots=[r.copy() for r in frozen["slots"]], **limits)
    if "native_pi" in source:
        require(source.pop("native_pi")["required"] and frozen["study"], "Missing Pi instructions")
    if "calibration" in source:
        evidence = source.pop("calibration")
        model = frozen["model"]
        study = frozen["study"]
        providers = {m: registered_provider(m, study) for m in cohort(study, model)["models"]}
        require(evidence["providers"] == providers and load(directory / "upstream.json") ==
                dict(model=model, provider=providers[model], first=1), "Changed provider policy")
        check_controls(evidence["references"], frozen["binaries"], platforms(frozen).values())
        control.update(binaries=frozen["binaries"], skill=frozen["skill"])
    tasks = {}
    for row in source["slots"]:
        inputs = row["prompt_sha256"], row.pop("public_sha256", None)
        require(tasks.setdefault(row["task"], inputs) == inputs, "Task inputs differ across conditions")
        if "base_prompt_sha256" in row:
            row["prompt_sha256"] = row.pop("base_prompt_sha256")
    if frozen.get("slot_budget_usd"):
        source.pop("slot_budget_usd")
        source.pop("study", None)
        source["repairs"] = control["repairs"]
        # The same task and treatment can have different local slot numbers
        # when a study changes its order or omits an entire condition.
        controls = {(r["task"], r["condition"]): r for r in control["slots"]}
        control["slots"] = [dict(controls[r["task"], "skill" if r["condition"] == "required" else r["condition"]],
                                 slot=r["slot"], condition=r["condition"])
                            for r in planned_slots(frozen)]
    require(source == dict(control, **limits), "Changed study inputs")
    external = {k: v for k, v in indexed(STUDY / "external.jsonl", ("slot", "task", "suite")).items()
                if k[0] == 0}
    for path in (directory.parent / "external").glob("*.json"):
        item = load(path)
        if item["slot"]:
            key = item["slot"], item["task"], item["suite"]
            require(key not in external and item["model"] == frozen["model"], key)
            external[key] = item

    previews, sessions, scripts = {}, {}, {}
    for row in frozen["slots"]:
        slot = row["slot"]
        folder = directory / f"slot-{slot:03d}"
        log = folder.with_suffix(".log")
        preview = dict(model=frozen["model"], slot=slot, task=row["task"], condition=row["condition"],
                       dataset=row["dataset"], **limits, status="pending")
        if frozen.get("slot_budget_usd"):
            for name in ("token_limit", "turn_limit", "call_limit"):
                preview.pop(name)
            preview["slot_budget_usd"] = frozen["slot_budget_usd"]
        previews[slot] = preview
        if not log.exists():
            continue
        if frozen.get("slot_budget_usd"):
            payments = [e["spend"] for e in records(log) if "spend" in e]
            if payments:
                preview["spent_usd"] = payments[-1]["session_usd"]
                preview["model_spent_usd"] = payments[-1]["model_usd"]
        try:
            completed_session(folder)
        except (FileNotFoundError, ValueError):
            # A transport failure is neither an answer nor a grading failure.
            preview["status"] = "interrupted" if "Traceback" in log.read_text(errors="replace") else "running"
            turns = [e for e in records(log) if "roundTokens" in e]
            if turns:
                preview.update(tokens=turns[-1]["tokens"], output=sum(t["output"] for t in turns))
            continue
        info, script = export_session(directory, row, frozen)
        sessions[slot], scripts[slot] = info, script
        preview.update(status="awaiting_grades", outcome=info["outcome"], tokens=info["tokens"],
                       output=info["output"], lines=info["lines"], bytes=info["bytes"],
                       repairs=max(0, len(info["reviews"]) - 1), script_sha256=info["script_sha256"])

    tables = clean_results(grades, frozen, sessions, mixed=True)
    cases = {(r["slot"], r["platform"]): r for r in tables}
    for slot, info in sessions.items():
        task = info["task"]
        if task in EXTERNAL:
            if any((slot, task, suite) not in external for suite in ("original", "layout")):
                continue
        elif scripts[slot] and any((slot, os) not in cases for os in platforms(frozen)):
            continue
        result = checked_score(frozen, info, scripts[slot].encode(), cases, external)
        previews[slot].update(result, status="scored")
    return list(previews.values())


def write_table(path, rows):
    def cell(name, value):
        if not isinstance(value, Decimal):
            return value
        # Retain receipt precision when a route reports fractions below 1e-10 USD.
        if name in {"openrouter_usd", "byok_estimate_usd", "total_usd", "passed_usd", "failed_usd"}:
            return format(value, f".{max(10, -value.as_tuple().exponent)}f")
        return format(value, ".10f")

    # Pending assignments have fewer fields than completed scripts.
    keys = list(dict.fromkeys(k for row in rows for k in row))
    tmp = path.with_suffix(".tmp")
    with tmp.open("w", newline="", encoding="utf8") as stream:
        writer = csv.DictWriter(stream, fieldnames=keys, lineterminator="\n")
        writer.writeheader()
        for row in rows:
            writer.writerow({k: cell(k, v) for k, v in row.items()})
    tmp.replace(path)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runs", type=Path, nargs="+", required=True)
    parser.add_argument("--grades", type=Path, nargs="*", default=[])
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    rows = []
    for directory, model in aligned_plans(args.runs):
        batch = progress(directory, args.grades)
        counts = Counter(r["status"] for r in batch)
        outcomes = Counter(r["outcome"] for r in batch if "outcome" in r)
        print(model, dict(counts), dict(outcomes), "repairs", sum(r.get("repairs", 0) for r in batch))
        rows.extend(batch)
    write_table(args.out, rows)


if __name__ == "__main__":
    main()
