"""Summarize a paired CSV by independent script, retaining undelivered slots."""

import argparse
from collections import Counter, defaultdict
import csv
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import profiles


def target_coverage(a, b):
    """Require full coverage independently on both guests. Preserve missing data."""
    fields = ("audit_write_steps", "audit_target_on_write")
    if any(r.get(k) in (None, "") for r in (a, b) for k in fields):
        return None
    covered = True
    for row in (a, b):
        required, observed = (int(row[k]) for k in fields)
        if not 0 <= observed <= required:
            raise ValueError("Inconsistent audited write counts")
        if required == 0:
            return None
        covered = covered and observed == required
    return covered


def paired(rows):
    by_slot = defaultdict(dict)
    fixed = ("route", "task", "card", "arm", "repetition", "prompt_sha256",
             "initial_sha256", "final_sha256", "freeze", "attempts", "status",
             "delivered", "first_gate", "script_bytes", "total_input", "total_output",
             "reported_cost", "seconds", "revisions", "model", "provider")
    for row in rows:
        group = by_slot[row["slot"]]
        if row["platform"] in group:
            raise ValueError("Duplicate platform record")
        group[row["platform"]] = row

    by_condition = defaultdict(dict)
    for group in by_slot.values():
        if set(group) != {"linux", "darwin"}:
            raise ValueError("Unpaired script")
        a, b = group["linux"], group["darwin"]
        if any(a.get(k) != b.get(k) for k in fixed):
            raise ValueError("Inconsistent records for the same submission")
        condition = a["arm"]
        key = a["route"], a["task"], a["repetition"], a["card"]
        if key in by_condition[condition]:
            raise ValueError("Duplicate comparison unit")
        complete = a["complete"] == b["complete"] == "1"
        first = a["first_complete"] == b["first_complete"] == "1"
        delivered = a["delivered"] == "1"
        attempts = int(a["attempts"])
        first_gate = a.get("first_gate") == "1"
        if (not 1 <= attempts <= profiles.attempt_limit(condition)
                or first_gate != (delivered and attempts == 1)
                or complete and not delivered or first != (first_gate and complete)
                or (a["status"] == "delivered") != delivered):
            raise ValueError("Invalid submission status")
        by_condition[condition][key] = dict(
            delivered=delivered, complete=complete, first=first, attempts=attempts,
            first_gate=first_gate, status=a["status"],
            checks=int(a["revisions"]) + 1 if a.get("revisions") else 0,
            seconds=float(a.get("seconds") or 0),
            tokens=int(a["total_input"]) + int(a["total_output"]),
            cost=float(a["reported_cost"]) if a["reported_cost"] else None,
            size=int(a.get("script_bytes") or 0),
            data_call=all(int(r.get("audit_data_calls") or 0) > 0 for r in (a, b)),
            target_coverage=target_coverage(a, b),
            wrong_write=any(int(r.get("wrong_with_changes") or 0) for r in (a, b)),
            wrong_success=any(int(r.get("wrong_success") or 0) for r in (a, b)),
        )
    if not by_condition or len({frozenset(g) for g in by_condition.values()}) != 1:
        raise ValueError("Empty or unbalanced conditions")
    return by_condition


def totals(entries):
    items = list(entries)
    result = {key: sum(e[key] for e in items) for key in (
        "first_gate", "delivered", "first", "complete", "attempts", "checks", "tokens",
        "wrong_write", "wrong_success", "data_call")}
    result.update(
        scheduled=len(items),
        statuses=dict(Counter(e["status"] for e in items)),
        gate_by_attempt={n: sum(e["delivered"] and e["attempts"] <= n for e in items)
                         for n in (1, 3, 5, 10)},
        no_submission=sum(e["status"] not in ("delivered", "rejected") for e in items),
        recovered=sum(e["complete"] and not e["first"] for e in items),
        data_call_complete=sum(e["complete"] and e["data_call"] for e in items),
        target_audited_complete=sum(e["complete"] and e["target_coverage"] is not None for e in items),
        target_covered_complete=sum(e["complete"] and e["target_coverage"] is True for e in items),
        by_attempt={n: sum(e["complete"] and e["attempts"] <= n for e in items)
                    for n in (1, 3, 5, 10)},
        reported_cost=sum(e["cost"] or 0 for e in items),
        missing_cost=sum(e["cost"] is None for e in items),
    )
    return result


def report(groups, baseline):
    reference = groups[baseline]
    for name, group in groups.items():
        both = [k for k in group if reference[k]["complete"] and group[k]["complete"]]
        left = [k for k in group if reference[k]["complete"] and not group[k]["complete"]]
        right = [k for k in group if not reference[k]["complete"] and group[k]["complete"]]
        result = dict(arm=name, **totals(group.values()))
        result.update(both=len(both), baseline_only=len(left), this_only=len(right),
                      neither=len(group)-len(left)-len(right)-len(both))
        result["on_shared_successes"] = {
            arm: {metric: sum(groups[arm][k][metric] for k in both)
                  for metric in ("attempts", "size", "tokens", "seconds")}
            for arm in (baseline, name)
        }
        for field, pos in (("route", 0), ("task", 1)):
            result[field] = {v: totals(e for k, e in group.items() if k[pos] == v)
                             for v in sorted({k[pos] for k in group})}
        yield result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path)
    parser.add_argument("--baseline", default="unix")
    parser.add_argument("--tasks", nargs="+")
    args = parser.parse_args()
    with args.csv.open(encoding="utf-8", newline="") as stream:
        groups = paired(csv.DictReader(stream))
    if args.baseline not in groups:
        parser.error("Missing baseline")
    if args.tasks:
        if set(args.tasks) - {k[1] for k in groups[args.baseline]}:
            parser.error("Unknown task")
        groups = {arm: {k: e for k, e in g.items() if k[1] in args.tasks} for arm, g in groups.items()}
    print(json.dumps(list(report(groups, args.baseline)), indent=2))


if __name__ == "__main__":
    main()
