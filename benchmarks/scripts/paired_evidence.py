"""Export one row per planned answer and platform, including missing answers.

Read saved receipts and results only. Keep probe observations separate from the
clean task score. This exporter never reads a credential or executes a script.
"""

import argparse
from collections import Counter
import csv
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from campaign import identity, read
import joint
import profiles


def read_batch(path):
    with path.open(encoding="utf8") as stream:
        return joint.index([json.loads(line) for line in stream])


def attach_probes(results, path):
    def identity_of(r):
        return tuple(r[k] for k in ("model", "arm", "task", "repetition", "platform",
                                     "prompt_sha256", "script_sha256", "binary_sha256"))

    expected = {identity_of(t): t for t in results.values() if t["delivered"] and t["arm"] not in profiles.BASELINES}
    for line in path.read_text(encoding="utf8").splitlines():
        probe = json.loads(line)
        target = expected.pop(identity_of(probe), None)
        if target is None:
            raise ValueError("Unexpected probe identity")
        mode = "audited_denial" if probe["arm"] in profiles.RESTRICTED else "audit_cli"
        if (probe["execution_mode"] != mode or target["environment"]["os"] != probe["guest_os"]
                or [c["name"] for c in probe["cases"]] != [c["name"] for c in target["cases"]]):
            raise ValueError("Different probe environment or scenarios")
        target["audit"] = probe
    if expected:
        raise ValueError("Incomplete probe replay")


def steps(trial):
    for c in trial.get("cases", ()):
        yield from c.get("runs", [c])


# The operation being evaluated depends on what the task must change.
# A text replacement counts for a literal substitution, not a document edit.
DOCUMENT_WRITES = frozenset(("set", "edit", "plan_apply"))
FILE_COPIES = frozenset(("copy", "batch_copy"))
WRITE_TARGETS = {
    **dict.fromkeys(("settings", "matrix", "capacity", "update", "release_note", "promote",
                     "ensure_alerts", "start_alerts", "ensure_limit", "stop_capture", "select_zone",
                     "retry_budget"), DOCUMENT_WRITES),
    **dict.fromkeys(("replace", "revise", "replace_pair"), frozenset(("replace",))),
    **dict.fromkeys(("copy", "artifacts", "distribute"), FILE_COPIES),
    **dict.fromkeys(("inventory", "catalog", "list_notes"), frozenset(("list",))),
}

# Native plans predating the explicit task map must retain their original denominator.
LEGACY_NATIVE_WRITE_TARGETS = {
    **WRITE_TARGETS,
    "tsv_edit": DOCUMENT_WRITES,
    "handoff": FILE_COPIES,
    **dict.fromkeys(("reports", "csv_report", "routing"), frozenset(("collect",))),
}

NATIVE_WRITE_TARGETS = {
    **LEGACY_NATIVE_WRITE_TARGETS,
    **dict.fromkeys(("reports","csv_report","routing"),frozenset(("query",))),
}


def native_write_targets(tasks):
    return {task: sorted(NATIVE_WRITE_TARGETS[task]) for task in tasks if task in NATIVE_WRITE_TARGETS}


def audit_counts(trial, targets=WRITE_TARGETS):
    target = targets.get(trial["task"])
    counts = Counter()
    for step in steps(trial.get("audit", trial)):
        counts["audit_parser_errors"] += sum(step.get("cli_errors", {}).values())
        counts["audit_denials"] += int("denial" in step)
        counts["audit_write_steps"] += int(step["requires_change"])
        used = False
        # Only a blocked script never reached the runtime probe.
        calls = () if step["verdict"] == "blocked" else step["calls"]
        if step["requires_change"]:
            counts["audit_write_calls"] += len(calls)
        for call in calls:
            counts["audit_calls"] += 1
            operation = call["operation"]
            if operation not in ("discovery", "other", "shell"):
                counts["audit_data_calls"] += 1
            if target and operation in target and call["status"] == 0:
                used = True
                counts["audit_target_success"] += 1
                counts["audit_batch_success"] += int(operation == "batch_copy")
        # Count at most one per step. An audit observes a successful operation
        # and the resulting tree, not which process wrote each byte.
        covered = used and step["requires_change"] and step["changed"] and step["verdict"] == "pass"
        counts["audit_target_on_write"] += int(covered)
        counts["audit_single_call_writes"] += int(covered and len(calls) == 1)
    if target is None:
        for name in ("audit_target_success", "audit_target_on_write", "audit_batch_success",
                     "audit_single_call_writes"):
            counts[name] = None
    return counts


def source_record(directory, job):
    name = job["id"]
    results = []
    for i in range(profiles.attempt_limit(job["arm"])):
        suffix = f"r{i}" if i else ""
        path = directory / (name + suffix + ".json")
        if path.exists():
            r = read(path)
            if r["id"] != name + suffix or i != len(results):
                raise ValueError("Wrong response file")
            results.append(r)
    if not results or results[0]["prompt_sha256"] != job["prompt_sha256"]:
        raise ValueError("Missing or stale request record")
    first, *repairs = results
    for record in results:
        if "script_sha256" in record:
            path = directory / (record["id"] + ".sh")
            if joint.sha(path.read_bytes()) != record["script_sha256"]:
                raise ValueError("Source changed after receipt")
    usage = [r.get("usage") or {} for r in results]
    return dict(
        slot=name, route=job["route"], task=job["task"], arm=job["arm"], card=job["card"],
        repetition=job["repetition"], provider=first.get("provider"), model=first.get("model"),
        prompt_sha256=job["prompt_sha256"], response_sha256=first.get("response_sha256"),
        initial_sha256=first.get("script_sha256"), finish=first.get("finish", first.get("error")),
        attempts=len(results), repair_answers=sum(bool(r.get("script_sha256")) for r in repairs),
        repair_sha256=repairs[-1].get("script_sha256") if repairs else None,
        first_input=usage[0].get("prompt_tokens"), first_output=usage[0].get("completion_tokens"),
        total_input=sum(u.get("prompt_tokens", 0) for u in usage),
        total_output=sum(u.get("completion_tokens", 0) for u in usage),
        reported_cost=sum(u["cost"] for u in usage) if all("cost" in u for u in usage) else None,
        seconds=round(sum(r["seconds"] for r in results), 3),
    )


def evidence(directory, plan, frozen, results, feedback, withheld):
    if any(set(batch) != set(frozen) for batch in results.values()):
        raise ValueError("Missing or extra platform scores")
    expected = {joint.key(identity(job, feedback)) for job in plan["jobs"]}
    if len(expected) != len(plan["jobs"]) or not set(frozen) <= expected:
        raise ValueError("Repeated or unexpected slot")
    environments = {}
    for job in plan["jobs"]:
        k = joint.key(identity(job, feedback))
        source = source_record(directory, job)
        row = frozen.get(k)
        if row:
            history = row["history"]
            joint.verify(row, history)
            if (not history or joint.receipt(history) != row["freeze"]
                    or history[0]["linux"]["script_sha256"] != source["initial_sha256"]
                    or history[0]["linux"]["prompt_sha256"] != source["prompt_sha256"]
                    or len(history) > source["attempts"]):
                raise ValueError("Broken link from prompt to guest")
            if any(pair["linux"]["script_sha256"] != read(directory / (job["id"] + f"r{i}.json")).get("script_sha256")
                   for i, pair in enumerate(history[1:], start=1)):
                raise ValueError("Broken link from prompt to guest")
        for platform, batch in results.items():
            record = dict(source, platform=platform, delivered=0, complete=0, first_complete=0)
            if not row:
                if source["initial_sha256"] and job["id"] not in withheld:
                    raise ValueError("Unaccounted script")
                reason = "withheld" if job["id"] in withheld else (
                    "no_script" if source["finish"] == "stop" else source["finish"])
                yield dict(record, status=reason)
                continue
            trial = batch[k]
            final = history[-1][platform]
            if (trial["platform"] != platform or trial["phase"] != "run"
                    or trial["environment"] != final["environment"]
                    or trial["environment"] != environments.setdefault(platform, trial["environment"])
                    or trial["freeze"] != row["freeze"]
                    or trial["prompt_sha256"] != source["prompt_sha256"]
                    or trial["script_sha256"] != final["script_sha256"]
                    or trial["delivered"] != joint.accepted(history[-1])):
                raise ValueError("Trial does not match frozen checks")
            accepted_first = joint.accepted(history[0])
            initial = trial if accepted_first else trial.get("initial", {})
            if initial and (initial["script_sha256"] != source["initial_sha256"]
                            or initial["prompt_sha256"] != source["prompt_sha256"]
                            or initial["platform"] != platform):
                raise ValueError("Raw replay does not match the initial submission")
            raw = initial.get("outcome", {})
            record.update(
                first_gate=int(accepted_first), first_issues=len(history[0][platform]["issues"]),
                first_issue=next((i["rule_id"] for i in history[0][platform]["issues"]), ""),
                first_complete=int(accepted_first and raw.get("complete", 0)),
                raw_first_complete=raw.get("complete"), raw_blocked=initial.get("blocked"),
                raw_invocations=raw.get("invocations"), raw_wrong_success=raw.get("wrong_success"),
                raw_wrong_changes=raw.get("wrong_with_changes"), revisions=len(history) - 1,
                final_issue=next((i["rule_id"] for i in final["issues"]), ""),
                final_sha256=final["script_sha256"], freeze=row["freeze"],
                binary_sha256=trial["environment"]["binary_sha256"],
            )
            if not trial["delivered"]:
                yield dict(record, status="rejected")
                continue
            record.update(trial["outcome"])
            script = directory / (row.get("repairs") or [row["script"]])[-1]
            content = script.read_bytes()
            if joint.sha(content) != final["script_sha256"]:
                raise ValueError("Export source differs from delivery")
            record.update(status="delivered", delivered=1, script_bytes=trial["script_bytes"],
                          source_mentions_afdata=int(b"afdata" in content),
                          elapsed_ms=sum(step["elapsed_ms"] for step in steps(trial)))
            if "audit" in trial:
                if trial["audit"]["script_sha256"] != final["script_sha256"]:
                    raise ValueError("Probe used a different script")
                counts = audit_counts(trial)
                for name in ("calls", "data_calls", "parser_errors", "denials", "batch_success",
                             "target_success", "target_on_write", "write_steps"):
                    record["audit_" + name] = counts["audit_" + name]
            yield record


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--feedback", choices=("static", "public"), default="public")
    parser.add_argument("--probe", action="store_true", help="Use independent probe-linux and probe-mac replays")
    args = parser.parse_args()
    d = args.directory
    plan = read(d / "plan.json")
    frozen = joint.index(read(d / "frozen.json"))
    batches = {p: read_batch(d / name) for p, name in (("linux", "run-linux.jsonl"), ("darwin", "run-mac.jsonl"))}
    if args.probe:
        for platform, name in (("linux", "probe-linux.jsonl"), ("darwin", "probe-mac.jsonl")):
            attach_probes(batches[platform], d / name)
    held = {name for name, decision in read(d / "reviewed.json").items() if decision == "withheld"}
    rows = list(evidence(d, plan, frozen, batches, args.feedback, held))
    fields = list(dict.fromkeys(k for row in rows for k in row))
    writer = csv.DictWriter(sys.stdout, fields, lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)


if __name__ == "__main__":
    main()
