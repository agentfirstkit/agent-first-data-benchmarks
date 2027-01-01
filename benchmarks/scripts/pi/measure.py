"""Verify and summarize a portable Bash study. No model, shell or guest execution."""

import argparse
import json
from pathlib import Path
from statistics import median
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from discovery import digest, joint_rows, key, require, score_logs, write_rows
from paired_evidence import WRITE_TARGETS
from pilot import system_guidance, task_prompt
from portable import TASKS
from portable_refs import REFERENCES
from profiles import PORTABLE_ARMS, REQUESTED
from study import STUDY, check_sources, references, replay, table

UNIX, WITH_CLI = PORTABLE_ARMS
SYSTEMS = ("linux", "darwin")


def strings(records):
    """Apply the CSV writer's scalar conversion, including its empty cell convention."""
    return [{k: "" if v is None else str(v) for k, v in row.items()} for row in records]


def controls(paths):
    """Rebuild the expected manifest from the two independent sets of human scripts."""
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp) / "references"
        references(folder)
        manifest = json.loads((folder / "review.json").read_text())
    scripts = {("reference", task, arm, 1): dict(script_sha256=digest(source.encode()))
               for arm, tasks in REFERENCES.items() for task, source in tasks.items()}
    results = score_logs(manifest, scripts, paths)
    for row in results:
        require(row["passed"] == row["cases"], "Reference failed")
        if row["arm"] == WITH_CLI and row["task"] in WRITE_TARGETS:
            require(row["required_writes"] == row["audit_target_on_write"] ==
                    row["injected"] == row["rejected_unchanged"] > 0, "Probe control failed")
    return results


def checked_sessions(folder):
    sessions = table(folder / "sessions.csv")
    archive = json.loads((folder / "submissions.json").read_text(encoding="utf8"))
    check_sources(sessions, archive)
    scripts = {key(r): r["source"].encode() for r in archive}
    prompts = {}
    for row in sessions:
        task, arm = row["task"], row["arm"]
        require(prompts.setdefault(task, row["agent_prompt_sha256"]) == row["agent_prompt_sha256"],
                "Different user prompts")
        require(digest(task_prompt(task, arm).encode()) == row["agent_prompt_sha256"],
                "Prompt differs from the task definition")
        require(row["guidance_sha256"] == digest(system_guidance(arm).encode()) and
                not row["skill_sha256"] and not row["first_skill_read"], "Unexpected guidance")
        require(sum(int(row[k]) for k in ("input", "cached", "output", "other_tokens")) ==
                int(row["total_tokens"]), "Inconsistent token total")
        if key(row) in scripts:
            data = scripts[key(row)]
            require(int(row["lines"]) == len(data.splitlines()) and
                    int(row["script_bytes"]) == len(data), "Inconsistent script size")
        else:
            require(row["outcome"] != "submitted" and not row["lines"] and not row["script_bytes"],
                    "Missing submitted source")
    return sessions


def checked_evidence(folder, sessions, calibration):
    by_key = {key(row): row for row in sessions}
    binaries = {}
    for row in sessions:
        for system in SYSTEMS:
            sha = row[system + "_sha256"]
            require(bool(sha) == (row["arm"] != UNIX), "Wrong binary availability")
            if sha:
                require(binaries.setdefault(system, sha) == sha, "Inconsistent live binary")
    expected = {(arm, task, system) for arm in PORTABLE_ARMS for task in TASKS for system in SYSTEMS}
    published = Path(__file__).resolve().parents[1] / "portable" / "controls.csv"
    sources = REFERENCES
    if calibration.resolve() == published:
        originals = json.loads((published.parent / "luna/control-sources.json").read_text(encoding="utf8"))
        sources = {UNIX: REFERENCES[UNIX], WITH_CLI: originals}
    for r in table(calibration):
        arm, task, system = r["arm"], r["task"], r["platform"]
        require((arm, task, system) in expected, "Unexpected reference")
        expected.remove((arm, task, system))
        require(r["binary_sha256"] == (binaries[system] if arm == WITH_CLI else "") and
                r["script_sha256"] == digest(sources[arm][task].encode()) and
                int(r["cases"]) == int(r["passed"]) == len(list(TASKS[task]())), "Reference mismatch")
        require(int(r["steps"]) == int(r["passed_steps"]) ==
                sum(1 + len(case.steps) for case in TASKS[task]()), "Reference step count")
        if arm == WITH_CLI and task in WRITE_TARGETS:
            require(int(r["required_writes"]) > 0 and r["required_writes"] ==
                    r["audit_target_on_write"] == r["injected"] == r["rejected_unchanged"],
                    "Incomplete reference probe")
    require(not expected, "Missing reference")
    if not any(r["script_sha256"] for r in sessions):
        require(not (folder / "evidence.csv").exists(), "Unexpected evidence")
        return []
    results = table(folder / "evidence.csv")
    for r in results:
        session = by_key[key(r)]
        require(r["script_sha256"] == session["script_sha256"] and
                r["binary_sha256"] == session[r["platform"] + "_sha256"], "Wrong script or binary")
        cases = list(TASKS[r["task"]]())
        failed = json.loads(r["failed_cases"])
        require(isinstance(failed, dict) and set(failed) <= {c.name for c in cases} and
                "pass" not in failed.values() and
                int(r["cases"]) == len(cases) == int(r["passed"]) + len(failed),
                "Inconsistent case results")
        require(int(r["required_writes"]) ==
                sum(c.after is not None and c.after != c.before for c in cases), "Wrong write count")
        for field in ("passed", "cases", "required_writes", "audit_target_on_write"):
            r[field] = int(r[field]) if r[field] else None
        target = r["arm"] != UNIX and r["task"] in WRITE_TARGETS
        require(target == (r["audit_target_on_write"] is not None) and
                0 <= (r["audit_target_on_write"] or 0) <= r["required_writes"],
                "Invalid target count")
        require(not r["blocked"] or r["passed"] == 0, "Blocked submission earned credit")
        require(0 <= int(r["rejected_unchanged"] or 0) <= int(r["injected"] or 0) <=
                r["required_writes"], "Inconsistent refusal counts")
        for field in ("false_success", "wrong_changes"):
            require(0 <= int(r[field]) <= int(r["steps"]) - int(r["passed_steps"]),
                    "More errors than failed steps")
    return results


def pairs(joint):
    groups = {}
    for row in joint:
        model, task, arm, rep = key(row)
        group = groups.setdefault((model, task, rep), {})
        require(arm in PORTABLE_ARMS and arm not in group, "Unexpected arm or duplicate")
        group[arm] = row
    for (model, task, rep), group in sorted(groups.items()):
        require(set(group) == set(PORTABLE_ARMS), "Missing arm")
        u, a = group[UNIX], group[WITH_CLI]
        verdict = {(1, 1): "both", (1, 0): "unix_only", (0, 1): "afdata_only",
                   (0, 0): "neither"}[u["joint_pass"], a["joint_pass"]]
        yield dict(model=model, task=task, repetition=rep, result=verdict,
                   unix_pass=u["joint_pass"], afdata_pass=a["joint_pass"],
                   adopted=a["joint_adoption"], unix_lines=u["lines"], afdata_lines=a["lines"])


def totals(rows):
    return {k: sum(int(r[k] or 0) for r in rows) for k in
            ("false_success", "wrong_changes", "injected", "rejected_unchanged", "steps")}


def deliveries(joint, results):
    """Keep budget snapshots in the evidence, outside submitted-script error totals."""
    submitted = {key(r) for r in joint if r["outcome"] == "submitted"}
    return [r for r in results if key(r) in submitted and not r["blocked"]]


def check_lint(folder, joint, evidence):
    """Reconstruct the earlier gate from diagnostics on the same scripts."""
    flagged = {key(row) for row in evidence if json.loads(row["static_rules"])}
    gated = []
    for row in joint:
        if key(row) in flagged:
            row = dict(row, script_pass=0, joint_pass=0,
                       joint_adoption=0 if row["joint_adoption"] is not None else None)
        gated.append(row)
    require(strings(gated) == table(folder / "with-lint.csv"), "Earlier scores differ beyond lint")
    print("Earlier lint gate", len(flagged), "flagged, main passes",
          {arm: sum(r["joint_pass"] for r in gated if r["arm"] == arm and r["task"] in WRITE_TARGETS)
           for arm in PORTABLE_ARMS})


def summarize(joint, results, matched):
    def counts(label, group):
        print(label, len(group), *[sum(row[k] or 0 for row in group)
                                  for k in ("unix_pass", "afdata_pass", "adopted")],
              *[sum(row["result"] == v for row in group)
                for v in ("both", "unix_only", "afdata_only", "neither")])

    print("group pairs unix afdata adopted both unix_only afdata_only neither")
    for main, label in ((True, "main"), (False, "control")):
        def select(rows):
            return [r for r in rows if (r["task"] in WRITE_TARGETS) == main]

        sample = select(matched)
        counts(label, sample)
        if main:
            for field in ("task", "model"):
                for value in sorted({r[field] for r in sample}):
                    counts(value, [r for r in sample if r[field] == value])
        both = [r for r in sample if r["result"] == "both"]
        if both:
            print("Matched median lines", {k: median(int(r[k + "_lines"]) for r in both)
                                           for k in ("unix", "afdata")})
        for arm in PORTABLE_ARMS:
            assigned = [r for r in select(joint) if r["arm"] == arm]
            print(arm, "assigned", len(assigned), "delivered",
                  sum(r["outcome"] == "submitted" for r in assigned),
                  "totals", {k: round(sum(float(r[k]) for r in assigned), 3)
                             for k in ("tool_starts", "agent_seconds", "total_tokens")})
            for system in SYSTEMS:
                scored = [r for r in deliveries(assigned, results) if r["platform"] == system]
                print(system, len(scored), "executed deliveries", totals(scored))


def check(folder, create=False):
    sessions = checked_sessions(folder)
    results = checked_evidence(folder, sessions, folder / "controls.csv")
    joint = list(joint_rows(sessions, results))
    require(strings(joint) == table(folder / "joint.csv"), "Joint scores differ")
    matched = list(pairs(joint))
    if create:
        write_rows(folder / "pairs.csv", matched)
    else:
        require(strings(matched) == table(folder / "pairs.csv"), "Paired scores differ")
    if (folder / "with-lint.csv").exists():
        check_lint(folder, joint, results)
    summarize(joint, results, matched)
    return sessions


def followup(folder, primary):
    """Verify common conditions against A. Never add a third arm to the primary pairs."""
    sessions = checked_sessions(folder)
    optional = {(r["model"], r["task"]): r for r in primary if r["arm"] == WITH_CLI}
    for row in sessions:
        reference = optional[row["model"], row["task"]]
        require(row["arm"] == REQUESTED and all(
            row[k] == reference[k] for k in ("agent_prompt_sha256", "inventory_position",
                                             "token_limit", "continue_on_length",
                                             "linux_sha256", "darwin_sha256")),
                "Follow-up differs from the corresponding original conditions")
    results = checked_evidence(folder, sessions, folder.parent / "controls.csv")
    joint = list(joint_rows(sessions, results))
    require(strings(joint) == table(folder / "joint.csv"), "Follow-up scores differ")
    for main, label in ((True, "main"), (False, "control")):
        group = [r for r in joint if (r["task"] in WRITE_TARGETS) == main]
        print("Requested", label, len(group), "passed", sum(r["joint_pass"] for r in group),
              "adopted", sum(r["joint_adoption"] or 0 for r in group) if main else "n/a")
        for row in group:
            print(row["task"], row["model"], row["outcome"], row["joint_pass"], row["joint_adoption"])
        for system in SYSTEMS:
            print(system, totals([r for r in deliveries(group, results) if r["platform"] == system]))


def compare(folder, paths):
    """A fresh build may have different digests. Keep the published receipts intact."""
    sessions = checked_sessions(folder)
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / "replay"
        replay(folder, out)
        manifest = json.loads((out / "review.json").read_text())
    scripts = {key(r): dict(script_sha256=r["script_sha256"]) for r in sessions if r["script_sha256"]}
    actual = strings(score_logs(manifest, scripts, paths))
    expected = table(folder / "evidence.csv")
    require(len(actual) == len(expected), "Replay size changed")
    changes = set()
    for old, new in zip(expected, actual):
        for field in old:
            if old[field] != new[field]:
                require(field in ("guest_os", "binary_sha256"), f"{key(old)} {old['platform']} "
                        f"{field} changed from {old[field]} to {new[field]}")
                changes.add((old["platform"], field, old[field], new[field]))
    for delta in sorted(changes):
        print("Environment changed", *delta)
    print(len(actual), "script/platform results reproduced")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="operation", required=True)
    for op in ("controls", "pair", "check", "compare"):
        command = sub.add_parser(op)
        if op == "check":
            command.add_argument("folder", type=Path, nargs="?", default=STUDY)
            command.add_argument("--requested", action="store_true",
                                 help="Also verify the independent follow-up")
        else:
            command.add_argument("folder", type=Path)
        if op in ("controls", "compare"):
            command.add_argument("logs", nargs=2, type=Path)
    args = parser.parse_args()
    if args.operation == "controls":
        write_rows(args.folder / "controls.csv", controls(args.logs))
    elif args.operation == "compare":
        compare(args.folder, args.logs)
    else:
        primary = check(args.folder, args.operation == "pair")
        if args.operation == "check" and args.requested:
            followup(args.folder / "requested", primary)


if __name__ == "__main__":
    main()
