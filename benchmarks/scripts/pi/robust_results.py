"""Collect, verify and summarize one model's portable evidence. Never run a submitted script."""

import argparse
from collections import Counter
import csv
import io
import json
from pathlib import Path
from statistics import median
import sys

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
from robust import (EXTERNAL, LEGACY_LIMITS, completed_session, conditions_for, planned_slots,
                    save, sha, study_limits)
from robust_cases import variants
from robust_review import controls
from paired_evidence import steps
from operation_audit import successful

STUDY = HERE.parent / "portable" / "luna"
PLATFORMS = {"linux": "linux", "darwin": "mac"}
USAGE = ("input", "output", "cached", "cacheWrite")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def load(path):
    return json.loads(path.read_bytes())


def records(path):
    for line in path.read_bytes().splitlines():
        if line.startswith(b"{"):
            yield json.loads(line)


def help_observations(trace):
    """Count complete afdata help envelopes returned by Bash, never shell source."""
    lengths, paths = [], set()
    navigation = interactions = 0
    before_result = None
    for event in trace:
        if event["request"]["op"] not in ("bash", "write", "edit", "read"):
            continue
        interactions += 1
        if event["request"]["op"] != "bash":
            continue
        output = event["reply"].get("result", {}).get("Linux", {}).get("text", "")
        for line in output.split("\n"):
            if '"result"' not in line:
                continue
            try:
                data = json.loads(line)
            except (ValueError, RecursionError):
                continue
            if not isinstance(data, dict) or data.get("kind") != "result":
                continue
            result = data.get("result")
            if not isinstance(result, dict):
                continue
            if result.get("code") != "help":
                # A visible envelope is an observation, not proof of execution.
                if before_result is None and isinstance(result.get("code"), str):
                    before_result = interactions - 1
                continue
            help_data = result.get("help")
            if not isinstance(help_data, dict):
                continue
            path = help_data.get("command_path")
            if isinstance(path, str) and (path == "afdata" or path.startswith("afdata ")):
                lengths.append(len(line.encode()))
                paths.add(path)
                navigation += int(bool(help_data.get("subcommands")) and not help_data.get("shapes"))
    return dict(json_help_events=len(lengths), json_help_bytes=sum(lengths),
                json_help_paths=len(paths), json_help_navigation=navigation,
                interactions_before_json_result=before_result)


def export_session(root, row, frozen):
    slot = row["slot"]
    path = root / f"slot-{slot:03d}"
    info = completed_session(path)
    model = frozen["model"]
    require(all(info[k] == v for k, v in row.items()) and info["model"] == model, slot)
    require(sha((path / "prompt.txt").read_bytes()) == info["prompt_sha256"], slot)
    skill = row["condition"] != "unix"
    arm = "portable_afdata" if skill else "portable_unix"
    require(info["binary_sha256"] == (frozen["binaries"]["linux"] if skill else None), slot)
    log = list(records(path.with_suffix(".log")))
    events = [e for e in log if "roundTokens" in e]
    stops = [e["limit"] for e in log if "limit" in e]
    unfunded = not events and frozen.get("slot_budget_usd") and stops == ["usd"]
    require((events or unfunded) and all(e["model"] == model and e["provider"] == "openrouter" for e in events), slot)
    require([e["turns"] for e in events] == list(range(1, len(events) + 1)), slot)
    usage = {k: sum(e[k] for e in events) for k in USAGE}
    require(sum(usage.values()) == sum(e["roundTokens"] for e in events) == (events[-1]["tokens"] if events else 0), slot)
    if frozen.get("slot_budget_usd"):
        charges = [e["spend"] for e in log if "spend" in e]
        require(len(charges) == len(events) and info["max_repairs"] is None, slot)
        require(not any(c["exhausted"] for c in charges[:-1]), slot)
        require(not unfunded or info["spend"]["exhausted"], slot)
        if charges:
            require(all(charges[-1][k] == v for k, v in info["spend"].items()), slot)
        require(not info["spend"]["over"] or info["outcome"] == "budget", slot)
    config = next(e for e in log if "pi" in e)
    programs = next(e["programs"] for e in log if "programs" in e)
    require(config["model"] == model, slot)
    limits = study_limits(frozen)
    actual = dict(token_limit=config["tokenLimit"],
                  max_output_tokens=config.get("maxOutputTokens", LEGACY_LIMITS["max_output_tokens"]),
                  turn_limit=config.get("turnLimit", LEGACY_LIMITS["turn_limit"]),
                  call_limit=config.get("callLimit", LEGACY_LIMITS["call_limit"]),
                  timeout_seconds=config.get("timeoutSeconds", LEGACY_LIMITS["timeout_seconds"]))
    require(study_limits(info) == actual == limits, slot)
    require(("afdata" in programs) == skill and "python" not in programs and "python3" not in programs, slot)
    visible = next(e["visible"] for e in log if "visible" in e)
    require(visible == (["agent-first-data"] if skill else []), slot)
    requests = [e for e in log if "requests" in e]
    require(all(r["requests"] == i and r["reminded"] for i, r in enumerate(requests, 1)), slot)
    if row["condition"] == "remind":
        require(len(requests) >= sum(e["stopReason"] != "aborted" for e in events), slot)
    else:
        require(not requests, slot)
    trace = [] if unfunded else list(records(path / (arm + ".jsonl")))
    observations = {}
    if "calibration" in frozen:
        upstream = frozen["calibration"]["providers"][model]
        sent = [e["upstream"] for e in log if "upstream" in e]
        require("upstream" in info and info["upstream"] == upstream and config["pi"] == frozen["calibration"]["pi"]
                and len(sent) >= sum(e["stopReason"] != "aborted" for e in events)
                and all(s == upstream for s in sent), "Missing or changed provider or SDK")
        observations = help_observations(trace)
    read = any(e["request"]["op"] == "read"
               and e["request"]["path"] == "agent/skills/agent-first-data/SKILL.md"
               and "result" in e["reply"] for e in trace)
    body = (path / "solution.sh").read_bytes() if info.get("script_sha256") else b""
    # Shell writes are observable only if the resulting content was later read.
    versions = {body} if body else set()
    for entry in trace:
        request, reply = entry["request"], entry["reply"]
        if request.get("path") == "solution.sh" and "result" in reply:
            if request["op"] == "write":
                versions.add(request["content"].encode())
            if request["op"] == "read":
                versions.add(reply["result"].encode())
    require(not body or sha(body) == info["script_sha256"], slot)
    reviews = info["reviews"]
    require([r["passed"] for r in reviews] == [e["passed"] for e in log if "submission" in e], slot)
    if info["outcome"] == "submitted":
        require(reviews and reviews[-1]["sha256"] == sha(body), slot)
    if info["outcome"] == "length":
        require(events[-1]["stopReason"] == "length", slot)
    require(bool(stops) == (info["outcome"] == "budget"), slot)
    return dict(**row, **limits, **observations, outcome=info["outcome"], limit=stops[0] if stops else None,
                reviews=reviews, pi=config["pi"], read_skill=read, reminders=len(requests),
                observed_versions=len(versions - {b""}),
                tools=dict(Counter(e["tool"] for e in log if "calls" in e and "tool" in e)),
                turns=len(events), **usage, tokens=sum(usage.values()),
                lines=len(body.splitlines()), bytes=len(body), script_sha256=info.get("script_sha256"),
                seconds=info["seconds"]), body.decode()


def slim_record(r):
    suites = {}
    errors = []
    for case in r["cases"]:
        name, suite = case["name"], case["suite"]
        group = suites.setdefault(suite, {})
        require(name not in group, (r["task"], suite, name))
        group[name] = case["verdict"]
        if case["verdict"] != "pass":
            for step in case.get("runs", [case]):
                if step["verdict"] != "pass":
                    errors.append(dict(suite=suite, case=name, step=step["name"], verdict=step["verdict"],
                                       exit=step.get("exit_code"), invalid=step.get("invalid_input"),
                                       changed=step.get("changed"), outside=step.get("outside_changed")))
    return dict(slot=r["slot"], task=r["task"], platform=r["platform"], os=r["guest_os"],
                script_sha256=r["script_sha256"], binary_sha256=r["binary_sha256"],
                suites=suites, errors=errors, blocked=r.get("blocked"))


def clean_results(paths, frozen, sessions, *, mixed=False):
    rows, probes = {}, {}
    for path in paths:
        for r in records(path):
            if mixed and r["model"] != frozen["model"]:
                continue
            key = (r["slot"], r["platform"])
            info = sessions[r["slot"]]
            skill = info["condition"] != "unix"
            binary = frozen["binaries"][PLATFORMS[r["platform"]]] if skill else None
            require(r["binary_sha256"] == binary and r["model"] == frozen["model"]
                    and r["arm"] == ("portable_afdata" if skill else "portable_unix")
                    and r["script_sha256"] == info["script_sha256"] and r["task"] == info["task"], key)
            if r.get("execution_mode") == "audit_cli":
                require(key not in probes, key)
                probes[key] = dict(Counter(successful(call for step in steps(r) for call in step.get("calls", []))))
            else:
                require(key not in rows and not r.get("execution_mode"), key)
                rows[key] = slim_record(r)
    require(probes.keys() <= rows.keys(), "Orphan audit")
    return [dict(rows[key], audit=probes.get(key)) for key in sorted(rows)]


def attach_key_checks(paths, results, references, study_model):
    # Separate post-generation experiment. It never changes the primary score.
    index = {(model, r["slot"], r["platform"]): r for model, rows in
             ((study_model, results), ("control", references)) for r in rows}
    for path in paths:
        for r in records(path):
            base = index[r["model"], r["slot"], r["platform"]]
            extra = slim_record(r)
            require(all(extra[k] == base[k] for k in ("task", "script_sha256", "binary_sha256", "os"))
                    and set(extra["suites"]) == {"keys"} and "keys" not in base["suites"], r["slot"])
            base["suites"].update(extra["suites"])
            base["errors"].extend(extra["errors"])


def collect(args):
    root = args.runs
    out = args.study
    frozen = load(root / "plan.json")
    sessions, scripts = {}, {}
    for row in frozen["slots"]:
        sessions[row["slot"]], scripts[str(row["slot"])] = export_session(root, row, frozen)
    results = clean_results(args.results, frozen, sessions)
    references = [slim_record(r) for p in args.controls for r in records(p)]
    attach_key_checks(args.keys, results, references, frozen["model"])
    external = [load(p) for p in sorted(args.external.glob("*.json"))]
    out.mkdir(parents=True, exist_ok=True)
    save(out / "plan.json", frozen)
    save(out / "scripts.json", scripts)
    for name, values in (("sessions", sessions.values()), ("cases", results),
                         ("references", references), ("external", external)):
        with (out / (name + ".jsonl")).open("w", encoding="utf8") as stream:
            for record in values:
                stream.write(json.dumps(record, sort_keys=True, ensure_ascii=False, separators=(",", ":")) + "\n")


def check_cases(record, info, binary):
    task = info["task"]
    require(record["task"] == task and record["script_sha256"] == info["script_sha256"]
            and record["binary_sha256"] == binary, task)
    windows = record.get("platform") == "win32"
    expect = {(kind, case.name) for kind, case in variants(task, windows=windows)}
    expect.update((kind, case.name) for kind, case in variants(task, keys_only=True, windows=windows))
    suites = record["suites"]
    require({(kind, name) for kind, group in suites.items() for name in group} == expect, task)
    failures = {(kind, name) for kind, group in suites.items() for name, v in group.items() if v != "pass"}
    require(failures == {(e["suite"], e["case"]) for e in record["errors"]}, task)
    return not failures


def indexed(path, keys):
    result = {}
    for row in records(path):
        key = tuple(row[k] for k in keys)
        require(key not in result, key)
        result[key] = row
    return result


def platforms(frozen):
    if "native_pi" in frozen:
        require(frozen["native_pi"]["platforms"] == ["linux"] and set(frozen["binaries"]) == {"linux"}
                and conditions_for(frozen) == ("unix", "required"), "Invalid Linux-only plan")
        return {"linux": "linux"}
    return PLATFORMS


def check_controls(rows, binaries, systems=("linux", "mac")):
    """Calibrate each build on the same scripts, platforms and complete case sets."""
    require(set(systems) in ({"linux"}, {"linux", "mac"}), "Unknown calibration platforms")
    refs = {}
    for row in rows:
        key = row["task"], row["platform"]
        require(key not in refs, key)
        refs[key] = row
    # Validate the complete calibration against a single version of the
    # reference scripts. Mixing old and new controls invalidates a comparison.
    current = {task: source for _, task, _, _, source in controls()}
    published = {k:v.encode() for k,v in load(STUDY / "control-sources.json").items()}
    def matches(sources):
        return all(task in sources and row["script_sha256"] == sha(sources[task])
                   for (task, _), row in refs.items())
    require(matches(current) or matches(published), "Reference sources changed")
    selected = current if matches(current) else published
    for task, source in selected.items():
        for platform, name in PLATFORMS.items():
            if name not in systems:
                continue
            ref = refs.pop((task, platform), None)
            info = dict(task=task, script_sha256=sha(source))
            require(ref is not None and check_cases(ref, info, binaries[name]), (task, platform))
    require(not refs, "Unexpected controls")


def verify(out):
    frozen = load(out / "plan.json")
    scripts = load(out / "scripts.json")
    rows = list(records(out / "sessions.jsonl"))
    amount = frozen.get("slot_budget_usd")
    slots = planned_slots(frozen)
    require(len(rows) == len(frozen["slots"]) == len(scripts) == len(slots), "Incomplete study")
    require(frozen["model"] and frozen["repairs"] == (None if amount else 10) and "token_limit" in frozen, "Plan")
    check_controls(records(out / "references.jsonl"), frozen["binaries"])
    cases = indexed(out / "cases.jsonl", ("slot", "platform"))
    external = indexed(out / "external.jsonl", ("slot", "task", "suite"))
    for task in EXTERNAL:
        for suite in ("original", "layout"):
            control = external[0, task, suite]
            require(control["passed"] and control["exit_code"] == 0 and control["checks"]
                    and all(v == 1 for v in control["checks"].values()), task)
    prompts = {}
    scores = []
    for expected, planned, info in zip(slots, frozen["slots"], rows):
        slot, task, arm = info["slot"], info["task"], info["condition"]
        require(all(planned[k] == v for k, v in expected.items())
                and all(info[k] == v for k, v in planned.items()), slot)
        require(prompts.setdefault(task, info["prompt_sha256"]) == info["prompt_sha256"], task)
        body = scripts[str(slot)].encode()
        scores.append(checked_score(frozen, info, body, cases, external))
    require(not cases and len(external) == len(EXTERNAL) * 2, "Unexpected rows")
    return scores


def checked_score(frozen, info, body, cases, external):
    slot, task, arm = info["slot"], info["task"], info["condition"]
    require(study_limits(info) == study_limits(frozen), slot)
    require(info["lines"] == len(body.splitlines()) and info["bytes"] == len(body)
            and info["script_sha256"] == (sha(body) if body else None), slot)
    unfunded = not info["turns"] and frozen.get("slot_budget_usd") and info["limit"] == "usd"
    require(info["tokens"] == sum(info[k] for k in USAGE) and (info["turns"] > 0 or unfunded)
            and (info["reminders"] > 0) == (arm == "remind" and not unfunded), slot)
    reviews = info["reviews"]
    require((frozen["repairs"] is None or len(reviews) <= frozen["repairs"] + 1)
            and not any(r["passed"] for r in reviews[:-1]), slot)
    delivered = info["outcome"] == "submitted" and bool(reviews and reviews[-1]["passed"])
    if delivered:
        require(reviews[-1]["sha256"] == sha(body), slot)
    systems = {}
    used = None
    if task in EXTERNAL:
        suites = {}
        calls = []
        for kind in ("original", "layout"):
            result = external.pop((slot, task, kind))
            reference = external[0, task, kind]
            require(result["script_sha256"] == info["script_sha256"] and result["condition"] == arm
                    and result["input_sha256"] == reference["input_sha256"]
                    and result["checks"].keys() == reference["checks"].keys(), slot)
            accepted = result["exit_code"] == 0 and all(v == 1 for v in result["checks"].values())
            require(result["passed"] == accepted, slot)
            if arm == "required" and body:
                calls.extend(result["operations"])
            suites[kind] = {"external": "pass" if accepted else "fail"}
        if arm == "required" and body:
            used = int(bool(calls))
        systems["linux"] = suites
    elif body:
        seen = []
        for os, name in platforms(frozen).items():
            r = cases.pop((slot, os))
            check_cases(r, info, frozen["binaries"][name] if arm != "unix" else None)
            systems[name] = r["suites"]
            require((r["audit"] is not None) == (arm == "required" or (arm != "unix" and b"afdata" in body)), slot)
            seen.append(bool(r["audit"]))
        used = int(all(seen))
    return score(info, systems, delivered, used)


def score(info, systems, delivered, used):
    def good(values):
        return all(v == "pass" for v in values)
    original = {os: int(good(suites["original"].values())) for os, suites in systems.items()}
    joint = bool(original) and all(original.values())
    complete = joint and all(good(group.values()) for suites in systems.values()
                             for key, group in suites.items() if key != "keys")
    extended = complete and all(good(suites.get("keys", {}).values()) for suites in systems.values())
    row = {k: info[k] for k in ("slot", "task", "dataset", "condition", "outcome", "limit")}
    row.update(delivered=int(delivered), original=int(delivered and joint), robust=int(delivered and complete),
               extended=int(delivered and extended),
               saved_original=int(joint), saved_robust=int(complete), linux=original.get("linux"),
               mac=original.get("mac"), read_skill=int(info["read_skill"]), used=used)
    for kind in ("original", "layout", "root", "diagnostic", "keys"):
        keys = {key for suites in systems.values() for key in suites.get(kind, {})}
        passed = {k for k in keys if all(s[kind][k] == "pass" for s in systems.values())}
        row[kind + "_total"] = len(keys)
        row[kind + "_passed"] = len(passed)
        if kind in ("layout", "root", "keys"):
            eligible = {k for k in keys if all(s["original"][k] == "pass" for s in systems.values())}
            row[kind + "_pairs"] = len(eligible)
            row[kind + "_lost"] = len(eligible - passed)
    row.update(repairs=max(len(info["reviews"]) - 1, 0), observed_versions=info["observed_versions"],
               turns=info["turns"],
               tools=sum(info["tools"].values()), bash=info["tools"].get("bash", 0),
               reminders=info["reminders"], lines=info["lines"], bytes=info["bytes"],
               tokens=info["tokens"], **{k: info[k] for k in USAGE}, script_sha256=info["script_sha256"])
    if "json_help_events" in info:
        row.update(json_help_events=info["json_help_events"], json_help_bytes=info["json_help_bytes"])
    if "json_help_paths" in info:
        row.update({k: info[k] for k in ("json_help_paths", "json_help_navigation",
                                        "interactions_before_json_result", "seconds")})
        row["saved_extended"] = int(extended)
        # External graders return only pass/fail and cannot certify absence of damage.
        row["damage"] = (int(any("damage" in group.values() for suites in systems.values()
                                 for group in suites.values())) if used is not None and info["dataset"] != "external" else None)
    return row


def report(out, write=False):
    rows = verify(out)
    buf = io.StringIO()
    writer = csv.DictWriter(buf, fieldnames=list(rows[0]), lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    summary = out / "scores.csv"
    if write:
        summary.write_bytes(buf.getvalue().encode())
    require(buf.getvalue().encode() == summary.read_bytes(), "Stale scores")
    frozen = load(out / "plan.json")
    arms = conditions_for(frozen)
    endpoint = "extended" if frozen.get("slot_budget_usd") else "robust"
    wins = Counter(r["task"] for r in rows if r[endpoint])
    groups = {"all": rows, "portable": [r for r in rows if r["dataset"] != "external"],
              "external": [r for r in rows if r["dataset"] == "external"],
              "matched": [r for r in rows if wins[r["task"]] == len(arms)]}
    for group, items in groups.items():
        for arm in arms:
            selected = [r for r in items if r["condition"] == arm]
            if not selected:
                continue
            totals = {k: sum(r[k] for r in selected if r[k] is not None)
                      for k in ("delivered", "original", "robust", "extended", "used", "lines", "bytes",
                                "tokens", "output", "cached", "repairs", "layout_pairs", "layout_lost",
                                "keys_pairs", "keys_lost") if any(r[k] is not None for r in selected)}
            lengths = [r["lines"] for r in selected if r["lines"]]
            print(group, arm, len(selected), "median_lines", median(lengths) if lengths else None, totals)


def restore(out, target):
    """Materialize frozen files for guest replay. Credentials and agent traces stay private."""
    verify(out)
    scripts = load(out / "scripts.json")
    frozen = load(out / "plan.json")
    target.mkdir(mode=0o700)
    save(target / "plan.json", frozen)
    for row in records(out / "sessions.jsonl"):
        folder = target / ('slot-%03d' % row["slot"])
        folder.mkdir(mode=0o700)
        save(folder / "session.json", dict(row, model=frozen["model"], binary_sha256=frozen["binaries"]["linux"]
                                         if row["condition"] != "unix" else None))
        body = scripts[str(row["slot"])]
        if body:
            (folder / "solution.sh").write_bytes(body.encode())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--study", type=Path, default=STUDY)
    actions = parser.add_subparsers(dest="action", required=True)
    actions.add_parser("check")
    actions.add_parser("restore").add_argument("target", type=Path)
    new = actions.add_parser("collect")
    for name in ("runs", "external"):
        new.add_argument("--" + name, type=Path, required=True)
    for name in ("results", "controls", "keys"):
        new.add_argument("--" + name, type=Path, nargs="+", required=True)
    args = parser.parse_args()
    if args.action == "restore":
        restore(args.study, args.target)
    else:
        if args.action == "collect":
            collect(args)
        report(args.study, args.action == "collect")


if __name__ == "__main__":
    main()
