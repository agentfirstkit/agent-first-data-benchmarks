"""Two-phase Bash delivery. Only static diagnostics may select a revision."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

import preflight
import paired
import profiles


def diagnose(binary, arm, source):
    if not source.strip() or b"\x00" in source:
        return [{"rule_id": "invalid_source"}]
    if b"\r\n" in source:
        return [{"rule_id": "bash_crlf", "message": "Use LF line endings in Bash source"}]
    try:
        source.decode("utf8")
    except UnicodeError:
        return [{"rule_id": "invalid_encoding"}]
    syntax = subprocess.run(
        ["/bin/bash", "--noprofile", "--norc", "-n"], input=source,
        capture_output=True, env={"PATH": os.defpath, "LC_ALL": "C"}, timeout=30,
    )
    if syntax.returncode or syntax.stderr:
        return [{"rule_id": "bash_syntax", "message": syntax.stderr.decode("utf8", "replace")[:2048]}]
    if arm not in profiles.ARMS:
        raise ValueError("Unknown delivery arm")
    return preflight.comparison(binary, arm, source)


def select(binary, arm, versions):
    if arm not in profiles.ARMS or not 1 <= len(versions) <= 3:
        raise ValueError("Expected a comparison arm and at most two static repairs")
    history = []
    seen = set()
    for source in versions:
        if source in seen:
            raise ValueError("Repeated source is not a revision")
        seen.add(source)
        issues = diagnose(binary, arm, source)
        history.append(dict(sha256=hashlib.sha256(source).hexdigest(), size=len(source), issues=issues))
        if not issues:
            if len(history) != len(versions):
                raise ValueError("Revision after a clean check")
            break
    return history


def prepare(row, folder, binary):
    if set(row) - {"model", "arm", "task", "repetition", "script", "repairs", "delivery", "freeze"}:
        raise ValueError("Unexpected delivery options")
    mode = row["delivery"]
    if mode not in ("check", "run"):
        raise ValueError("Unknown delivery mode")
    versions = [(folder / "script.sh").read_bytes()]
    versions.extend((folder / f"repair{i}.sh").read_bytes() for i in range(len(row.get("repairs", []))))
    history = select(binary, row["arm"], versions)
    hashes = [entry["sha256"] for entry in history]
    result = {k: row[k] for k in ("model", "arm", "task", "repetition")}
    result.update(history=history, delivered=not history[-1]["issues"], phase=mode)
    binding = [result[k] for k in ("model", "arm", "task", "repetition")]
    binding.extend([hashes, result["delivered"]])
    result["receipt"] = hashlib.sha256(json.dumps(binding).encode()).hexdigest()
    if mode == "check":
        if "freeze" in row:
            raise ValueError("Freeze belongs to execution only")
        return result, None
    if row.get("freeze") != result["receipt"]:
        raise ValueError("Unfrozen or changed submission")
    return result, versions[-1] if result["delivered"] else None


def run_batch(rows, binary):
    from run import grade
    # Finish every gate before allowing any candidate to see a fixture.
    if any("feedback" in r for r in rows):
        from joint import evaluate
        yield from evaluate(rows, binary)
        return
    identities = {(r["model"], r["arm"], r["task"], r["repetition"]) for r in rows}
    if not rows or len(identities) != len(rows):
        raise ValueError("Empty or duplicate delivery")
    batch = [prepare(row, Path("candidates") / str(i), binary) for i, row in enumerate(rows)]
    if len({r["phase"] for r, _ in batch}) != 1:
        raise ValueError("Separate static feedback and frozen evaluation")
    for result, source in batch:
        if source is not None:
            with tempfile.TemporaryDirectory() as work:
                script = Path(work) / "job.sh"
                script.write_bytes(source)
                minimal = result["arm"] in profiles.RESTRICTED
                trial = grade(result["task"], script, result["arm"], result["model"],
                              result["repetition"], binary, deny_tools=minimal, audit_cli=minimal)
                if trial.get("blocked") or trial.get("preflight_issues"):
                    raise ValueError("Gate changed after freeze")
                if trial["script_sha256"] != result["history"][-1]["sha256"]:
                    raise ValueError("Graded bytes differ from frozen source")
                result.update(trial)
        if result["phase"] == "run":
            result["outcome"] = dict(summarize_delivery(result))
        yield result


def summarize_delivery(row):
    """Count harmful invocations, including intermediate lifecycle steps."""
    from collections import Counter
    from assess import inspect_trial
    result = Counter()
    if row["phase"] != "run":
        raise ValueError("Cannot score static feedback")
    if not row["delivered"]:
        if row.get("cases"):
            raise ValueError("Undelivered script reached runtime")
        return result
    counts, failures, _ = inspect_trial(row)
    result.update(counts)
    result["complete"] = int(not failures)
    result["scenarios_passed"] = len(row["cases"]) - len(failures)
    for case in row["cases"]:
        for run in case.get("runs", [case]):
            outcome = run.get("task_verdict", run["verdict"])
            result["invocations"] += 1
            result["timeouts"] += run["exit_code"] is None
            result["wrong_with_changes"] += run["changed"] and outcome != "pass"
            result["wrong_success_with_changes"] += run["changed"] and run["exit_code"] == 0 and outcome != "pass"
            result["invalid_accepted"] += run.get("invalid_input", False) and run["exit_code"] == 0
            result["missing_commands"] += run["exit_code"] in (126, 127)
    if row.get("task") in paired.PAIRS:
        first = {c["name"]: c.get("runs", [c])[0]["verdict"] for c in row["cases"]}
        for left, right in paired.PAIRS[row["task"]]:
            result["pairs"] += 1
            result["pairs_passed"] += first[left] == first[right] == "pass"
    return result
