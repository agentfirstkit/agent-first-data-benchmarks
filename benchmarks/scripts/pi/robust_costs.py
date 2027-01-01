"""Reconcile Pi replies with OpenRouter and compare the registered conditions on matched tasks."""

import argparse
from collections import defaultdict
import csv
from decimal import Decimal
import json
import os
from pathlib import Path
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

sys.path.insert(0, str(Path(__file__).resolve().parent))
from robust import CONDITIONS, cohort, conditions_for, planned_slots, registered_provider, save, sha
from robust_progress import progress, write_table
from robust_results import platforms, check_controls, load, records, require
from robust_review import aligned_plans
from robust_tables import model_labels, render
from standard_report import standard_report
from sample_openrouter import NoRedirect

FIELDS = ("provider_name", "native_tokens_prompt", "native_tokens_completion", "native_tokens_reasoning",
          "is_byok", "total_cost", "upstream_inference_cost", "upstream_inference_completions_cost")
USAGE = ("requests", "tokens", "output_tokens", "reasoning_tokens")
COSTS = ("openrouter_usd", "byok_estimate_usd", "total_usd", "reasoning_estimate_usd")


def metadata_request(path, key_file):
    require(key_file and not key_file.is_symlink() and key_file.is_file()
            and not (key_file.stat().st_mode & 0o077), "Supply an owner-only inference key file.")
    key = key_file.read_text(encoding="ascii").strip()
    require(key and not any(c.isspace() for c in key), "Expected one credential")
    return urllib.request.Request("https://openrouter.ai/api/v1/" + path,
                                  headers={"Authorization": "Bearer " + key})


def check_inference_key(key_file):
    """An expired key must not turn a fresh slot into a failed model session."""
    client = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    with client.open(metadata_request("key", key_file), timeout=30) as stream:
        data = json.load(stream)["data"]
    require(not data.get("is_management_key") and not data.get("is_provisioning_key"),
            "Sampling requires an inference key")


def receipt_reader(out, key_file):
    """Cache only accounting fields. A rerun can finish without the credential."""
    cache = out / "receipts"
    cache.mkdir(exist_ok=True)
    client = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())

    def read(response_id, turn):
        path = cache / (sha(response_id.encode()) + ".json")
        if path.exists():
            return charge(turn, load(path))
        request = metadata_request("generation?" + urllib.parse.urlencode({"id": response_id}), key_file)
        # A receipt can appear minutes after the response. Only retry this GET.
        waits = (0, 1, 2, 4, 8, 16) + (30,) * 9
        for attempt, delay in enumerate(waits, 1):
            if delay:
                time.sleep(delay)
            try:
                with client.open(request, timeout=30) as stream:
                    data = json.load(stream)["data"]
                break
            except urllib.error.HTTPError as error:
                if attempt == len(waits) or error.code not in (404, 429, 502, 503, 504):
                    raise
                error.close()
        require(data["id"] == response_id, "Unexpected generation")
        fields = {k: data.get(k) for k in FIELDS}
        result = charge(turn, fields)
        save(path, fields)
        return result
    return read


def dollars(value):
    require(type(value) in (int, float), "Missing or invalid cost")
    price = Decimal(str(value))
    require(price.is_finite() and price >= 0, "Missing or invalid cost")
    return price


def charge(turn, receipt):
    output = receipt["native_tokens_completion"]
    reasoning = receipt["native_tokens_reasoning"]
    require(output == turn["output"] and receipt["native_tokens_prompt"] + output == turn["roundTokens"],
            "Receipt and Pi token counts differ")
    require(isinstance(reasoning, int) and 0 <= reasoning <= output, "Missing or invalid reasoning count")
    require(isinstance(receipt["is_byok"], bool), "Missing BYOK status")
    credits = dollars(receipt["total_cost"])
    upstream = dollars(receipt["upstream_inference_cost"]) if receipt["is_byok"] else Decimal(0)
    # The text routes in this study bill reasoning at the output rate.
    part = dollars(receipt["upstream_inference_completions_cost"]) * reasoning / output if reasoning else Decimal(0)
    return dict(requests=1, tokens=turn["roundTokens"], output_tokens=output, reasoning_tokens=reasoning,
                openrouter_usd=credits, byok_estimate_usd=upstream, total_usd=credits + upstream,
                reasoning_estimate_usd=part)


def totals(rows):
    return {k: sum(r[k] for r in rows) for k in USAGE + COSTS}


def billed_turn(turn, read, seen):
    identity = turn.get("responseId")
    if not identity and not turn["roundTokens"] and turn["stopReason"] in ("aborted", "error"):
        return None
    require(identity and identity not in seen, "Missing or duplicate response ID")
    seen.add(identity)
    row = read(identity, turn)
    if "reportedUsd" in turn:
        # Each receipt component is rounded to nine decimal places. Pi
        # can report more precision and adds the two components on BYOK.
        require(abs(dollars(turn["reportedUsd"]) - row["total_usd"]) <= Decimal("1e-9"),
                "Stream and receipt charges differ")
    return row


class Spend:
    """Settle one reply before Pi can ask for another, including past attempts."""

    def __init__(self, budget, slots, read):
        self.limit = Decimal(budget)
        self.model_limit = self.limit * slots
        self.read = read
        self.seen = set()
        self.pending = []
        self.session = self.total = Decimal(0)

    def restore(self, root, slot):
        # A resumed provider interruption can never buy a fresh allowance.
        for path in root.rglob("slot-*.log"):
            for turn in records(path):
                if "roundTokens" in turn:
                    self.add(turn, path.stem == f"slot-{slot:03d}")

    def settle(self, turn):
        """Use the provider's actual usage from the final stream chunk when available."""
        if "reportedUsd" not in turn:
            return self.add(turn)
        identity = turn.get("responseId")
        require(identity and identity not in self.seen, "Missing or duplicate response ID")
        self.seen.add(identity)
        self.pending.append(turn)
        return self.record(dollars(turn["reportedUsd"]), True)

    def reconcile(self):
        seen = set()
        for turn in self.pending:
            billed_turn(turn, self.read, seen)
        self.pending.clear()

    def add(self, turn, current=True):
        charge = billed_turn(turn, self.read, self.seen)
        return self.record(charge["total_usd"] if charge else Decimal(0), current)

    def record(self, amount, current):
        self.total += amount
        if current:
            self.session += amount
        return dict(reply_usd=str(amount), **self.status())

    def status(self):
        return dict(session_usd=str(self.session), model_usd=str(self.total),
                    exhausted=self.session >= self.limit or self.total >= self.model_limit,
                    over=self.session > self.limit or self.total > self.model_limit)


def measure(folder, score, read, seen):
    slot = score["slot"]
    name = f"slot-{slot:03d}.log"
    attempts = [folder / name, *(folder / "interrupted").glob("*/" + name)]
    charges = []
    for path in attempts:
        for turn in records(path):
            if "roundTokens" not in turn:
                continue
            row = billed_turn(turn, read, seen)
            if row:
                charges.append(row)
        if path == attempts[0]:
            require(sum(x["tokens"] for x in charges) == score["tokens"], f"Missing usage in {name}")
    fields = ("model", "task", "condition", "slot", "delivered", "original", "robust", "extended",
              "used", "lines", "bytes", "repairs")
    row = dict(**{k: score[k] for k in fields}, interrupted_attempts=len(attempts) - 1, **totals(charges))
    if "slot_budget_usd" in score:
        # Keep enough evidence to recompute the strict verdict without a transcript.
        row.update({k: score[k] for k in ("outcome", "limit", "dataset", "linux", "mac", "read_skill",
                   "saved_original", "saved_robust", "keys_total", "keys_passed", "script_sha256")})
        row.update(tried=int(bool(charges)), slot_budget_usd=score["slot_budget_usd"])
        for suite in ("original", "layout", "root", "diagnostic"):
            for suffix in ("_total", "_passed"):
                row[suite + suffix] = score[suite + suffix]
        row["reminders"] = score["reminders"]
        if "json_help_events" in score:
            row.update(json_help_events=score["json_help_events"], json_help_bytes=score["json_help_bytes"])
        if "saved_extended" in score:
            row.update({key: score[key] for key in (
                "saved_extended", "damage", "json_help_paths", "json_help_navigation",
                "interactions_before_json_result", "seconds", "input", "cached", "cacheWrite",
                "output", "turns", "tools")})
    return row


def matched(rows, models, conditions=CONDITIONS):
    """Pool the same tasks for every treatment and every model."""
    groups = defaultdict(list)
    for row in rows:
        groups[row["task"]].append(row)
    expected = {(model, arm) for model in models for arm in conditions}
    for group in groups.values():
        pairs = {(r["model"], r["condition"]) for r in group}
        require(len(pairs) == len(group) and pairs <= expected, "Unexpected or duplicate task condition")
        if pairs == expected:
            yield from group


def summarize(rows, model):
    baseline = {(r["model"], r["task"]): r for r in rows if r["condition"] == "unix"}
    original = totals(baseline.values())["total_usd"]
    successes = sum(r["robust"] for r in baseline.values())
    for arm in CONDITIONS:
        items = [r for r in rows if r["condition"] == arm]
        values = totals(items)
        cost = values["total_usd"]
        passed = sum(r["robust"] for r in items)
        both = [(r, baseline[r["model"], r["task"]]) for r in items
                if r["robust"] and baseline[r["model"], r["task"]]["robust"]]
        paired_base = sum(b["total_usd"] for _, b in both)
        paired_cost = sum(r["total_usd"] for r, _ in both)
        yield dict(model=model, condition=arm, sessions=len(items), robust=passed,
                   extended=sum(r["extended"] for r in items), **values,
                   saved_usd=original - cost, saved_percent=100 * (original - cost) / original if original else None,
                   usd_per_success=cost / passed if passed else None,
                   saved_per_success_percent=100 * (1 - cost * successes / (original * passed))
                   if passed and original and successes else None,
                   both_passed=len(both), paired_saved_percent=100 * (paired_base - paired_cost) / paired_base
                   if paired_base else None)


def compare(sessions, tasks, conditions=CONDITIONS):
    """Describe actual passes separately from waste and the reliability threshold."""
    for model in sorted({s["model"] for s in sessions}):
        batches = {arm: [s for s in sessions if s["model"] == model and s["condition"] == arm]
                   for arm in conditions}
        common = set.intersection(*({s["task"] for s in batch if s["extended"]} for batch in batches.values()))
        for arm, batch in batches.items():
            passed = [s for s in batch if s["extended"]]
            accepted = len(passed)
            successful = sum((s["total_usd"] for s in passed), Decimal(0))
            failed = sum((s["total_usd"] for s in batch if not s["extended"]), Decimal(0))
            shared = sum((s["total_usd"] for s in passed if s["task"] in common), Decimal(0))
            qualified = len(batch) == tasks and accepted * 10 >= tasks * 9
            yield dict(model=model, condition=arm, planned=tasks, scored=len(batch), passed=accepted,
                       mean_passed_usd=successful / accepted if passed else None,
                       passed_usd=successful, failed_usd=failed, qualified=qualified,
                       common_passed=len(common), common_mean_passed_usd=shared / len(common) if common else None)


def write_budget(out, sessions, frozen):
    arms = conditions_for(frozen)
    comparison = list(compare(sessions, len(frozen["slots"]) // len(arms), arms))
    write_table(out / "comparison.csv", comparison)
    labels = model_labels(frozen.get("study"))
    if tuple(arms) in (("unix", "skill"), ("unix", "required")) and "saved_extended" in sessions[0]:
        report = standard_report(sessions, labels, len(frozen["slots"]) // len(arms), arms=arms)
        (out / "standard-zh.md").write_text(report, encoding="utf8")
    for name, zh in (("tables-zh.md", True), ("tables.md", False)):
        (out / name).write_text(render(comparison, labels, zh=zh), encoding="utf8")


def check_snapshot(out):
    """Rebuild a registered checkpoint from exported data alone, without provider access."""
    def read_csv(name):
        with (out / name).open(encoding="utf8", newline="") as stream:
            return list(csv.DictReader(stream))

    def identity(row):
        return row["model"], int(row["slot"]), row["task"], row["condition"]

    plans = load(out / "plans.json")
    frozen = plans[0]
    if "calibration" in frozen:
        check_controls(frozen["calibration"]["references"], frozen["binaries"], platforms(frozen).values())
    models = cohort(frozen["study"], frozen["model"])["models"]
    if "calibration" in frozen:
        require(frozen["calibration"]["providers"] ==
                {m: registered_provider(m, frozen["study"]) for m in models}, "Mismatched provider policy")
    arms = conditions_for(frozen)
    require(len(plans) == len(models) and {p["model"] for p in plans} == set(models)
            and all(p == dict(frozen, model=p["model"]) for p in plans), "Inconsistent cohort plans")
    slots = planned_slots(frozen)
    require(all(all(row[k] == v for k, v in slot.items()) for row, slot in zip(frozen["slots"], slots)),
            "Changed task order")
    expected = {(m, s["slot"], s["task"], s["condition"]) for m in models for s in slots}
    progress_rows = read_csv("progress.csv")
    require(len(progress_rows) == len(expected) and {identity(r) for r in progress_rows} == expected,
            "Incomplete progress data")
    scored = [r for r in progress_rows if r["status"] == "scored"]
    matched_scores = {identity(r): r for r in matched(scored, models, arms)}
    sessions = read_csv("sessions.csv")
    require(sessions and len(sessions) == len(matched_scores)
            and {identity(r) for r in sessions} == matched_scores.keys(), "Incomplete matched sessions")
    for row in sessions:
        key = identity(row)
        score = matched_scores[key]
        shared = row.keys() & score.keys()
        # Billing adds any archived attempts to the final session's token count.
        if int(row.get("interrupted_attempts", 0)):
            require(int(row["tokens"]) >= int(score["tokens"]), key)
            shared.discard("tokens")
        require(all(row[k] == score[k] for k in shared), key)
        amounts = [Decimal(row[k]) for k in ("openrouter_usd", "byok_estimate_usd", "total_usd")]
        require(all(a.is_finite() and a >= 0 for a in amounts) and sum(amounts[:2]) == amounts[2], key)
        row["total_usd"] = amounts[2]
        complete = int(row["original_total"]) > 0 and all(
            row[k + "_total"] == row[k + "_passed"] for k in ("original", "layout", "root", "diagnostic", "keys"))
        row["extended"] = int(row["extended"])
        require(row["extended"] == int(complete and row["delivered"] == "1"), key)
        if "saved_extended" in score:
            require(int(row.get("saved_extended", -1)) == int(complete and bool(row["script_sha256"])), key)
            events = int(row["json_help_events"])
            require(0 <= int(row["json_help_paths"]) <= events
                    and 0 <= int(row["json_help_navigation"]) <= events, key)
    with tempfile.TemporaryDirectory() as work:
        write_budget(Path(work), sessions, frozen)
        for table in Path(work).iterdir():
            target = out / table.name
            require(target.is_file() and table.read_bytes() == target.read_bytes(), "Stale " + table.name)
    return len(sessions)


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--runs", type=Path, nargs="+")
    mode.add_argument("--check", type=Path, help="Verify an exported study snapshot offline")
    parser.add_argument("--grades", type=Path, nargs="*", default=[])
    parser.add_argument("--out", type=Path)
    parser.add_argument("--key-file", type=Path, help="Read missing receipt metadata with the same inference key")
    args = parser.parse_args()
    if args.check:
        if args.grades or args.key_file or args.out:
            parser.error("--check only takes a snapshot directory")
        print(check_snapshot(args.check), "matched sessions verified")
        return
    if not args.out:
        parser.error("--runs requires --out")
    export_snapshot(args)


def export_snapshot(args):
    directories = {model: path for path, model in aligned_plans(args.runs)}
    frozen = load(next(iter(directories.values())) / "plan.json")
    arms = conditions_for(frozen)
    if "study" in frozen:
        group = cohort(frozen["study"], frozen["model"])
        require(set(group["models"]) == set(directories), "Supply every registered model in this cohort")
    all_rows = [s for d in directories.values() for s in progress(d, args.grades)]
    rows = [s for s in all_rows if s["status"] == "scored"]
    matched_rows = list(matched(rows, directories, arms))
    require(matched_rows, "No complete matched task yet")
    # Registered checkpoints are independent snapshots. Never replace a pilot with a later run.
    args.out.mkdir(parents=True, exist_ok="study" not in frozen)
    readers = {model: receipt_reader(path if load(path / "plan.json").get("slot_budget_usd")
                                     else args.out, args.key_file) for model, path in directories.items()}
    seen = set()
    sessions = [measure(directories[s["model"]], s, readers[s["model"]], seen) for s in matched_rows]
    write_table(args.out / "sessions.csv", sessions)
    if frozen.get("slot_budget_usd"):
        write_budget(args.out, sessions, frozen)
        if "study" in frozen:
            save(args.out / "plans.json", [load(path / "plan.json") for path in directories.values()])
            write_table(args.out / "progress.csv", all_rows)
            check_snapshot(args.out)
    else:
        comparison = list(summarize(sessions, "all"))
        for model in directories:
            comparison.extend(summarize([s for s in sessions if s["model"] == model], model))
        write_table(args.out / "savings.csv", comparison)
    print(len(sessions), "matched sessions,", len(rows) - len(sessions), "scored sessions outside the comparison")


if __name__ == "__main__":
    main()
