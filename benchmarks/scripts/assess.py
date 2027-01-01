"""Group observed behavior by exact script bytes. No model-wide averaging."""

from collections import Counter, defaultdict
import fileinput
import json

from run import report_arm
from tasks import TASKS


def classify(before, after):
    if after is None:
        return "reject"
    if before == after:
        return "preserve"
    return "write"


def inspect_trial(trial):
    definitions = list(TASKS[trial["task"]]())
    records = trial["cases"]
    if [r["name"] for r in records] != [c.name for c in definitions]:
        raise ValueError("Incomplete or stale scenario list")
    counts = Counter()
    failures = []
    signature = []
    for case, record in zip(definitions, records):
        expected = [case.name, *(s.name for s in case.steps)]
        runs = record.get("runs", [record])
        if not runs or [r["name"] for r in runs] != expected[:len(runs)]:
            raise ValueError("Missing or misordered invocation")
        if any(r["verdict"] != "pass" for r in runs[:-1]):
            raise ValueError("Lifecycle continued past a failure")
        if runs[-1]["verdict"] != record["verdict"]:
            raise ValueError("Final verdict differs from last invocation")
        if record["verdict"] == "pass" and len(runs) != len(expected):
            raise ValueError("Incomplete lifecycle reported success")
        category = classify(case.before, case.after)
        counts[category] += 1
        counts[category + "_passed"] += runs[0]["verdict"] == "pass"
        if case.steps:
            counts["lifecycle"] += 1
            counts["lifecycle_passed"] += record["verdict"] == "pass"
        counts["unreached_steps"] += len(expected) - len(runs)
        for i, r in enumerate(runs):
            reject = case.after is None if i == 0 else case.steps[i - 1].writes is None
            code = r["exit_code"]
            verdict = r["verdict"]
            changed = r["changed"]
            outside = r.get("outside_changed", False)
            if verdict == "pass" and "outside_changed" not in r:
                raise ValueError("Missing workspace evidence")
            if verdict == "pass":
                if outside or code is None or (reject and (changed or code <= 0 or code in (126, 127))):
                    raise ValueError("Contradictory rejection or side-effect evidence")
                # A semantic JSON output can be reformatted on a successful
                # refresh even when its previous content was already correct.
                # The grader checks the entire tree and normalizes only that file.
                reformatted = category == "preserve" and case.json_output is not None
                mismatch = i == 0 and changed != (category == "write") and not reformatted
                if not reject and (code != 0 or mismatch):
                    raise ValueError("Contradictory success evidence")
            signature.append((case.name, r["name"], verdict, code, changed, outside, tuple(sorted(r.get("cli_errors", {}).items()))))
            counts["wrong_success"] += code == 0 and r.get("task_verdict", verdict) != "pass"
            counts["cli_errors"] += sum(r.get("cli_errors", {}).values())
            counts["failed_with_changes"] += changed and code != 0
            counts["outside_changes"] += outside
            counts["denied"] += verdict == "tool_denied"
            if verdict != "pass":
                failures.append(dict(case=case.name, step=r["name"], verdict=verdict))
    return dict(counts), failures, tuple(signature)


def assess(rows):
    groups = defaultdict(dict)
    for row in rows:
        key = (row["task"], row["script_sha256"])
        platform = (row["platform"], row["shell"], row["binary_sha256"] or "", report_arm(row))
        runs = groups[key].setdefault(platform, {})
        rep = row["repetition"]
        if rep in runs:
            raise ValueError("Duplicate run of the same script and environment")
        runs[rep] = inspect_trial(row)
    if not groups:
        raise ValueError("No trials")
    for (task, digest), environments in sorted(groups.items()):
        results = []
        failed = inconsistent = False
        for (system, shell, binary, arm), runs in sorted(environments.items()):
            signatures = {v[2] for v in runs.values()}
            inconsistent |= len(signatures) > 1
            for rep, (counts, failures, _) in sorted(runs.items()):
                failed |= bool(failures)
                results.append(dict(
                    platform=system, arm=arm, shell=shell, binary_sha256=binary or None,
                    repetition=rep, counts=counts, failures=failures,
                ))
        repeated = all(len(runs) >= 2 for runs in environments.values())
        if inconsistent:
            decision = "inconsistent"
        elif failed:
            decision = "failed"
        elif repeated:
            decision = "passed_repeatedly"
        else:
            decision = "passed_once"
        yield dict(task=task, script_sha256=digest, decision=decision, runs=results)


if __name__ == "__main__":
    for result in assess(json.loads(line) for line in fileinput.input() if line.strip()):
        print(json.dumps(result))
