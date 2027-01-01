"""Combine reviewed Pi discovery sessions and verify clean, audit and refusal replays."""

import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
from paired_evidence import WRITE_TARGETS, audit_counts, steps
from pilot import SPECIFIC_DESCRIPTION, install_skill, inventory, system_guidance
from profiles import BASELINES, DISCOVERY_ARMS, GUARDED_SKILL_ARMS
from tasks import PILOT_TASKS
from portable import TASKS as PORTABLE
from run import review_replays


def digest(data):
    return hashlib.sha256(data).hexdigest()


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def key(row):
    return row["model"], row["task"], row["arm"], int(row["repetition"])


def rows(path):
    with path.open(encoding="utf8") as stream:
        for line in stream:
            if line.startswith("{"):
                yield json.loads(line)


def write_rows(path, records):
    with path.open("x", encoding="utf8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(records[0]), lineterminator="\n")
        writer.writeheader()
        writer.writerows(records)


def document_events(result):
    """Observe complete events in Bash output. Only the grader has a runtime probe."""
    for line in result.get("text", "").splitlines():
        if not line.startswith("{"):
            continue
        try:
            event = json.loads(line)
        except (ValueError, RecursionError):
            continue
        item = event.get("result")
        if event.get("kind") != "result" or not isinstance(item, dict):
            continue
        code = item.get("code")
        if code == "help":
            help_data = item.get("help")
            if isinstance(help_data, dict) and help_data.get("command_path") in (
                    "afdata set", "afdata edit", "afdata plan apply"):
                yield ("help", help_data["command_path"])
        elif code in ("document_set", "document_edited", "batch_applied"):
            yield ("result", code)


def paired_document_events(results):
    left, right = (set(document_events(results[name])) for name in ("Linux", "macOS"))
    return {kind for kind, _ in left & right}


def session(folder, row):
    model, task, arm, rep = key(row)
    require(arm in DISCOVERY_ARMS and (task in PILOT_TASKS or task in PORTABLE) and rep >= 1,
            "Unexpected trial")
    receipt = folder / "trial.json"
    metadata = json.loads(receipt.read_text()) if receipt.exists() else {}
    if metadata:
        require(key(metadata) == key(row) and metadata["inventory_offset"] == row["inventory_offset"],
                "Wrong session receipt")
    missing = not row.get("script")
    if missing:
        require(not (folder / "review.json").exists() and not (folder / (arm + ".sh")).exists(),
                "Cannot omit an exported submission")
        script = None
    else:
        require(row["script"] == arm + ".sh", "Expected sibling submission")
        script = (folder / row["script"]).read_bytes()
    prompt = (folder / (arm + ".txt")).read_bytes()
    for source in (metadata, row):
        if "agent_prompt_sha256" in source:
            require(digest(prompt) == source["agent_prompt_sha256"], "Incorrect agent prompt hash")
    require(b"afdata" not in prompt.lower(), "Tool named in task")
    events = list(rows(folder.parent / (folder.name + ".log")))
    require("reminder" not in metadata and not any("reminded" in event for event in events),
            "Cannot pool reminder sessions with the original study")
    turns = [e for e in events if "stopReason" in e]
    limits = [e["limit"] for e in events if "limit" in e]
    require(len(limits) == int(row["outcome"] == "budget"), "Budget stop differs from Pi log")
    expected_stop = {"length": "length", "provider_error": "error"}.get(row["outcome"], "stop")
    require(turns and (row["outcome"] == "budget" or turns[-1]["stopReason"] == expected_stop),
            "Incomplete trial")
    require(all(e["model"] == row["model"] and e["provider"] == "openrouter" for e in turns),
            "Model or route changed")
    with tempfile.TemporaryDirectory() as tmp:
        files, description = install_skill(Path(tmp), arm)
    if arm in ("skill_specific", *GUARDED_SKILL_ARMS):
        require(description == SPECIFIC_DESCRIPTION, "Task-oriented description changed")
    programs = inventory(arm, row.get("inventory_offset", 0))
    expected_inventory = [programs] if programs else []
    require([e["programs"] for e in events if "programs" in e] == expected_inventory,
            "Unexpected Bash inventory")
    expected = ["agent-first-data"] if description else []
    require([e for e in events if "visible" in e] == [
        dict(visible=expected, description=description)], "Unexpected visibility")
    # Older launchers only exported the system prompt on normal return.
    # Keep failed starts in the denominator using Pi's own visibility log.
    system_path = folder / (arm + "-system.txt")
    guidance = system_guidance(arm)
    if not missing or metadata or system_path.exists():
        system = system_path.read_text()
        if guidance:
            require(system.count(guidance) == 1, "Missing or repeated system guidance")
            system = system.replace(guidance, "")
        require("afdata-reliability" not in system and "afdata set " not in system, "Tool leakage")
        if description:
            require(description in system and "<available_skills>" in system, "Missing Pi skill")
        else:
            require("afdata" not in system.lower() and "<available_skills>" not in system,
                    "Unexpected baseline hint")
    main = "agent/skills/agent-first-data/SKILL.md"
    reads = []
    writes = []
    document_help = []
    document_results = []
    bash_requests = 0
    trace = folder / (arm + ".jsonl")
    requests = () if missing and not trace.exists() else rows(trace)
    for i, entry in enumerate(requests, 1):
        req, reply = entry["request"], entry["reply"]
        name = req.get("path")
        if req["op"] == "read" and name == main and "result" in reply:
            require(main in files and reply["result"] == files[main], "Wrong skill contents")
            reads.append(i)
        if req["op"] == "write" and name == "solution.sh" and "result" in reply:
            writes.append(i)
        if req["op"] == "bash":
            bash_requests += 1
            if "result" not in reply:
                continue
            observed = paired_document_events(reply["result"])
            if "help" in observed:
                document_help.append(i)
            if "result" in observed:
                document_results.append(i)
    tokens = {k: sum(t[k] for t in turns) for k in ("input", "cached", "output")}
    # Pi reports cumulative totals. These logs did not record all cache
    # categories, so keep the difference separate from new input and cost.
    tokens["other_tokens"] = turns[-1]["tokens"] - sum(tokens.values())
    require(tokens["other_tokens"] >= 0, "Inconsistent token accounting")
    seconds = row.get("agent_seconds", "")
    if missing:
        seconds = next((e["agent_seconds"] for e in events
                        if e.get("arm") == arm and "agent_seconds" in e), "")
    return script, dict(model=model, task=task, arm=arm, repetition=rep, outcome=row["outcome"],
                        budget_limit=limits[0] if limits else "",
                        script_sha256=digest(script) if script is not None else "",
                        agent_prompt_sha256=digest(prompt),
                        guidance_sha256=digest(guidance.encode()) if guidance else "",
                        inventory_position=position(programs),
                        token_limit=metadata.get("token_limit", ""),
                        continue_on_length=metadata.get("continue_on_length", ""),
                        linux_sha256=metadata.get("binaries", {}).get("linux", ""),
                        darwin_sha256=metadata.get("binaries", {}).get("darwin", ""),
                        skill_sha256=digest(files[main].encode()) if files else "",
                        body_sha256=digest(files[main].split("\n", 3)[3].encode()) if files else "",
                        first_skill_read=reads[0] if reads else "",
                        first_document_help=document_help[0] if document_help else "",
                        first_document_result=document_results[0] if document_results else "",
                        first_script_write=writes[0] if writes else "",
                        lines=len(script.splitlines()) if script is not None else "",
                        script_bytes=len(script) if script is not None else "",
                        agent_seconds=seconds, pi_turns=len(turns),
                        bash_requests=bash_requests,
                        tool_starts=sum("tool" in e and "calls" in e for e in events),
                        total_tokens=turns[-1]["tokens"], **tokens,
                        length_stops=sum(t["stopReason"] == "length" for t in turns),
                        continuations=sum(e.get("continuation") == "length" for e in events))


def incomplete(folder):
    """Account for a model that started but did not export a candidate."""
    row = json.loads((folder / "trial.json").read_text())
    log = folder.parent / (folder.name + ".log")
    events = list(rows(log))
    turns = [e for e in events if "stopReason" in e]
    require(turns, "Pre-model infrastructure failure")
    reason = turns[-1]["stopReason"]
    if any("limit" in e for e in events):
        outcome = "budget"
    elif reason == "length":
        outcome = "length"
    elif reason == "error":
        outcome = "provider_error"
    else:
        require(reason == "stop" and any(error in log.read_text() for error in (
            "RuntimeError: Missing submission", "RuntimeError: Guest read failed:")),
            "Missing review file without a recorded failure")
        outcome = "missing"
    return dict(row, outcome=outcome)


def position(programs):
    return programs.index("afdata") + 1 if programs and "afdata" in programs else ""


def verify_plan(plan, sessions):
    """A missing run must not silently improve the completion rate."""
    with plan.open(encoding="utf8") as stream:
        slots = list(csv.DictReader(stream))
    expected = {key(slot): slot for slot in slots}
    require(len(slots) == len(expected), "Duplicate planned session")
    for record in sessions:
        slot = expected.pop(key(record), None)
        require(slot is not None, "Unplanned session")
        programs = inventory(slot["arm"], int(slot["inventory_offset"]))
        require(str(position(programs)) == str(record["inventory_position"]),
                "Inventory order differs from plan")
        for field in ("token_limit", "continue_on_length"):
            require(slot[field] == str(record[field]), "Budget policy differs from plan")
    require(not expected, "Missing planned session")


def prepare(folders, out, truncated=(), plan=None):
    """Run only after human review. Do not execute or import the candidates."""
    trials = {}
    for folder in folders:
        review = folder / "review.json"
        replays = json.loads(review.read_text()) if review.exists() else [incomplete(folder)]
        first = replays[0]
        require(key(first) not in trials, "Duplicate session")
        require(all(key(r) == key(first) and r.get("script") == first.get("script") for r in replays),
                "Expected one trial per directory")
        script, counters = session(folder, first)
        trials[key(first)] = (first, script, counters)
    for folder, task, arm, rep in truncated:
        folder = Path(folder)
        events = rows(folder.parent / (folder.name + ".log"))
        model = next(e["model"] for e in events if "stopReason" in e)
        row = dict(task=task, arm=arm, repetition=int(rep), model=model,
                   outcome="length", agent_seconds="")
        require(key(row) not in trials, "Duplicate session")
        script, counters = session(Path(folder), row)
        trials[key(row)] = (row, script, counters)
    require(trials, "No submissions")
    if plan:
        verify_plan(plan, [counters for _, _, counters in trials.values()])
    results = []
    manifest = []
    prompts = {}
    bodies = {}
    out.mkdir(mode=0o700)
    for index, (_, (first, script, counters)) in enumerate(sorted(trials.items()), 1):
        task = first["task"]
        prompt_hash = counters["agent_prompt_sha256"]
        require(prompts.setdefault(task, prompt_hash) == prompt_hash,
                "User prompts differ for the same task")
        body = counters["body_sha256"]
        if body:
            require(bodies.setdefault(first["arm"], body) == body, "Skill changed within arm")
        results.append(counters)
        if script is None:
            continue
        name = f"submission-{index}.sh"
        (out / name).write_bytes(script)
        submission = dict(first, script=name)
        manifest.extend(review_replays([submission]))
        if task in WRITE_TARGETS and first["arm"] not in BASELINES:
            manifest.append(dict(submission, audit_cli=True, refuse_target=True))
    if "skill_current" in bodies and "skill_specific" in bodies:
        require(bodies["skill_current"] == bodies["skill_specific"], "Description control lost")
    if "skill_specific" in bodies and "skill_guarded" in bodies:
        require(bodies["skill_specific"] != bodies["skill_guarded"], "Identical skill bodies")
    require(len({bodies[a] for a in GUARDED_SKILL_ARMS if a in bodies}) <= 1,
            "Skill body control lost")
    write_rows(out / "sessions.csv", results)
    (out / "review.json").write_text(json.dumps(manifest, indent=2) + "\n")


def signature(trial):
    # The probe also labels parser errors. Compare actual task outcomes, then
    # keep those extra diagnostics separate from the uninstrumented score.
    return [(s["name"], s["exit_code"], s.get("task_verdict", s["verdict"]),
             s["changed"], s["requires_change"])
            for s in steps(trial)]


def evidence(clean, audit, refusal):
    model, task, arm, rep = key(clean)
    cases = list((PORTABLE[task] if task in PORTABLE else PILOT_TASKS[task])())
    require([c["name"] for c in clean["cases"]] == [c.name for c in cases],
            "Unexpected case list")
    require((audit is None) == (arm in BASELINES), "Unexpected audit coverage")
    if audit:
        require(signature(clean) == signature(audit), "Audit changed an observed result")
    records = list(steps(clean))
    passed = sum(c["verdict"] == "pass" for c in clean["cases"])
    failures = [x for x in records if x["verdict"] != "pass"]
    counts = audit_counts(audit) if audit else {}
    if audit:
        require(counts["audit_target_on_write"] == audit["audit_counts"]["audit_target_on_write"],
                "Target coverage differs from the guest replay")
    injected = safe = None
    if refusal:
        probes = [s for s in steps(refusal) if s["requires_change"] and
                  any(c.get("injected") for c in s.get("calls", []))]
        injected = len(probes)
        safe = sum(s["verdict"] == "refused" and not s["changed"] and
                   s["exit_code"] > 0 and s["exit_code"] not in (126, 127) for s in probes)
    record = dict(model=model, task=task, arm=arm, repetition=rep, platform=clean["platform"],
                guest_os=clean["guest_os"], script_sha256=clean["script_sha256"],
                binary_sha256=clean["binary_sha256"], passed=passed, cases=len(cases),
                steps=len(records), passed_steps=len(records) - len(failures),
                required_writes=sum(c.after is not None and c.after != c.before for c in cases),
                correct_writes=sum(s["requires_change"] and s["verdict"] == "pass" for s in records),
                false_success=sum(s["exit_code"] == 0 for s in failures),
                wrong_changes=sum(s["changed"] for s in failures),
                refused_valid=sum(s["verdict"] == "refused" for s in failures),
                audit_calls=counts.get("audit_calls"), audit_target_on_write=counts.get("audit_target_on_write"),
                audit_parser_errors=counts.get("audit_parser_errors"),
                audit_write_calls=counts.get("audit_write_calls"),
                audit_single_call_writes=counts.get("audit_single_call_writes"),
                injected=injected, rejected_unchanged=safe,
                failed_cases=json.dumps({c["name"]: c["verdict"] for c in clean["cases"]
                                         if c["verdict"] != "pass"}, separators=(",", ":")))
    if task in PORTABLE:
        record["blocked"] = clean.get("blocked", "")
        rules = {issue["rule_id"] for issue in clean["preflight_issues"]}
        record["static_rules"] = json.dumps(sorted(rules))
    return record


def joint_rows(sessions, evidence_rows):
    """One slot per independent session, including trials without a file."""
    by_platform = {}
    for record in evidence_rows:
        group = by_platform.setdefault(key(record), {})
        require(record["platform"] not in group, "Duplicate platform result")
        group[record["platform"]] = record
    for session_row in sessions:
        model, task, arm, rep = key(session_row)
        group = by_platform.pop(key(session_row), {})
        expected = {"linux", "darwin"} if session_row["script_sha256"] else set()
        require(set(group) == expected, "Missing or unexpected platform result")
        records = list(group.values())
        delivered = session_row["outcome"] == "submitted"
        require(not delivered or records, "Delivery without scores")
        clean = all(r["passed"] == r["cases"] for r in records) if records else None
        passed = delivered and clean
        covered = None
        if task in WRITE_TARGETS and arm not in BASELINES:
            covered = int(passed and all(
                r["required_writes"] > 0 and r["audit_target_on_write"] == r["required_writes"]
                for r in records))
        yield dict(model=model, task=task, arm=arm, repetition=rep, outcome=session_row["outcome"],
                   script_pass=int(clean) if records else None, joint_pass=int(passed),
                   joint_adoption=covered, read_skill=int(bool(session_row["first_skill_read"])),
                   inventory_position=session_row["inventory_position"], lines=session_row["lines"],
                   tool_starts=session_row["tool_starts"], agent_seconds=session_row["agent_seconds"],
                   total_tokens=session_row["total_tokens"])
    require(not by_platform, "Scores without session")


def report(folder, paths):
    submissions = json.loads((folder / "review.json").read_text())
    with (folder / "sessions.csv").open() as stream:
        sessions = list(csv.DictReader(stream))
    scripts = {key(r): r for r in sessions if r["script_sha256"]}
    if not scripts:
        require(not submissions and not paths, "Unexpected replay without a script")
        write_rows(folder / "joint.csv", list(joint_rows(sessions, [])))
        return
    results = score_logs(submissions, scripts, paths)
    joint = list(joint_rows(sessions, results))
    write_rows(folder / "evidence.csv", results)
    write_rows(folder / "joint.csv", joint)


def score_logs(submissions, scripts, paths):
    """Match both guest logs to the manifest and any recorded live binary digests."""
    require(len(paths) == 2, "Provide both guest logs for exported scripts")
    trials = {}
    hashes = {}
    for path in paths:
        records = list(rows(path))
        require(len(records) == len(submissions), "Missing guest rows")
        for row, trial in zip(submissions, records):
            mode = ("refuse_target" if row.get("refuse_target") else
                    "audit_cli" if row["audit_cli"] else "clean")
            platform = trial["platform"]
            receipt = scripts[key(row)]
            live_binary = receipt.get(platform + "_sha256")
            require(not live_binary or live_binary == trial["binary_sha256"],
                    "Binary changed between live session and replay")
            require(key(row) == key(trial) and trial["script_sha256"] == receipt["script_sha256"] and
                    trial.get("execution_mode", "clean") == mode, "Replay identity mismatch")
            require((trial["binary_sha256"] is None) == (row["arm"] in BASELINES),
                    "Unexpected program availability")
            require(hashes.setdefault((platform, row["arm"] in BASELINES), trial["binary_sha256"])
                    == trial["binary_sha256"],
                    "Inconsistent guest binary")
            group = trials.setdefault((*key(row), platform), {})
            require(mode not in group, "Repeated guest row")
            group[mode] = trial
    require({os_name for os_name, _ in hashes} == {"linux", "darwin"} and len(trials) == 2 * len(scripts),
            "Unpaired scores")
    return [evidence(group["clean"], group.get("audit_cli"), group.get("refuse_target"))
            for _, group in sorted(trials.items())]


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="mode", required=True)
    prep = sub.add_parser("prepare")
    prep.add_argument("folder", type=Path)
    prep.add_argument("reviewed", nargs="+", type=Path)
    prep.add_argument("--plan", type=Path, help="Check all assigned model, task and arm slots")
    prep.add_argument("--truncated", action="append", default=[], nargs=4,
                      metavar=("DIR", "TASK", "ARM", "REP"),
                      help="Include a length stop with no exported script or grading rows")
    score = sub.add_parser("report")
    score.add_argument("folder", type=Path)
    score.add_argument("logs", nargs="*", type=Path,
                       help="Both guest logs, or none when there are no scripts to replay")
    args = parser.parse_args()
    if args.mode == "prepare":
        prepare(args.reviewed, args.folder, args.truncated, args.plan)
    else:
        report(args.folder, args.logs)


if __name__ == "__main__":
    main()
