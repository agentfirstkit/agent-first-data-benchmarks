"""Join two guest checks without exposing private results to the repair step."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import profiles

FIELDS = ("model", "arm", "task", "repetition", "feedback")
SYSTEMS = ("linux", "darwin")


def key(row):
    return tuple(row[k] for k in FIELDS) + (row.get("skill"),)


def index(rows):
    lookup = {key(r): r for r in rows}
    if len(lookup) != len(rows) or not rows:
        raise ValueError("Empty or duplicate joint batch")
    return lookup


def sha(data):
    return hashlib.sha256(data).hexdigest()


def receipt(data):
    return sha(json.dumps(data, sort_keys=True, separators=(",", ":")).encode())


def accepted(pair):
    return all(not check["issues"] for check in pair.values())


def verify(row, history):
    if len(history) > profiles.attempt_limit(row["arm"]):
        raise ValueError("Exceeded the submission budget")
    seen = set()
    for i, pair in enumerate(history):
        if set(pair) != set(SYSTEMS):
            raise ValueError("Missing platform")
        left, right = (pair[name] for name in SYSTEMS)
        for system, check in pair.items():
            if (key(check) != key(row) or check["platform"] != system
                    or check["phase"] != "check" or check["prior"] != receipt(history[:i])
                    or (i and check["environment"] != history[0][system]["environment"])):
                raise ValueError("Changed submission, guest or check history")
        if (left["script_sha256"] != right["script_sha256"]
                or left["prompt_sha256"] != right["prompt_sha256"]
                or (i and left["prompt_sha256"] != history[0]["linux"]["prompt_sha256"])):
            raise ValueError("Checks refer to different bytes")
        if i and accepted(history[i-1]):
            raise ValueError("Revision after first joint acceptance")
        if left["script_sha256"] in seen:
            raise ValueError("Repeated source")
        seen.add(left["script_sha256"])


def merge(rows, linux, darwin):
    platforms = {"linux": index(linux), "darwin": index(darwin)}
    expected = index(rows)
    if any(set(batch) != set(expected) for batch in platforms.values()):
        raise ValueError("Unpaired platform checks")
    for identity, row in expected.items():
        if row["delivery"] != "check" or "freeze" in row:
            raise ValueError("Only unfrozen check rows can be merged")
        pair = {os_name: batch[identity] for os_name, batch in platforms.items()}
        history = [*row.get("history", ()), pair]
        if len(history) != len(row.get("repairs", [])) + 1:
            raise ValueError("Missing revision")
        verify(row, history)
        yield dict(row, delivery="run", history=history, freeze=receipt(history))


def revise(row, filename):
    history = row["history"]
    verify(row, history)
    if (row["delivery"] != "run" or row["freeze"] != receipt(history)
            or accepted(history[-1]) or len(history) >= profiles.attempt_limit(row["arm"])):
        raise ValueError("No revision available")
    updated = dict(row, delivery="check", repairs=[*row.get("repairs", []), filename])
    del updated["freeze"]
    return updated


def inspect_python(source):
    """Parse only literal, single-quoted standalone Python stdin programs.
    Never execute a string or expand a shell fragment to diagnose it.
    """
    import ast
    import re
    lines = source.decode().splitlines()
    for i, line in enumerate(lines):
        match = re.fullmatch(r"(?:exec +)?python3 +- *(?:\"[^\"]*\" *)*<< *'([a-zA-Z_]\w*)'", line)
        if not match:
            continue
        try:
            end = lines.index(match[1], i+1)
        except ValueError:
            continue
        try:
            ast.parse("\n".join(lines[i+1:end]))
        except SyntaxError as error:
            return [{"rule_id": "python_syntax", "line": i+1+(error.lineno or 1)}]
    return []


def public_failure(source, sample, audit, binary):
    issue = dict(rule_id="public_example", verdict=sample["verdict"],
                 exit_code=sample["exit_code"], changed=sample["changed"])
    if sample["exit_code"] in (126, 127):
        issue["rule_id"] = "command_unavailable"
    # A runtime parser error can be invisible in both the script's own
    # stderr and its final exit status. Never return untrusted output.
    if audit and audit.get("cli_errors"):
        issue["cli_errors"] = audit["cli_errors"]
        commands = {
            "batch_copy": ["file", "stage"], "copy": ["file", "copy"],
            "replace": ["text", "replace"], "list": ["file","list"],
            "read": ["read"], "type": ["type"],
            "plan_apply": ["plan", "apply"],
            "set": ["set"], "edit": ["edit"], "query":["query"],
        }
        for call in audit["calls"]:
            if call["status"] != 1 or call["operation"] not in commands:
                continue
            help_bytes = subprocess.check_output(
                [binary, *commands[call["operation"]], "--help"], timeout=15,
                env={"PATH": os.defpath},
            )
            help_model = json.loads(help_bytes)["result"]["help"]
            issue["command_path"] = help_model["command_path"]
            issue["usage"] = min((s["usage"] for s in help_model["shapes"]), key=len)
            break
    return [issue, *inspect_python(source)]


def public_issues(source, task, arm, score, script, binary):
    """Expose only fixed public data and bounded diagnostics from the guest."""
    import paired

    def steps(result):
        for case in result["cases"]:
            yield from case.get("runs", [case])

    failures = [s for s in steps(score(script, public=True)) if s["verdict"] != "pass"]
    if not failures:
        return []
    audit = {}
    if arm not in profiles.BASELINES:
        audit = {s["name"]: s for s in steps(score(script, public=True, audit_cli=True))}
    issues = []
    for sample in failures:
        name = sample["name"]
        result = public_failure(source, sample, audit.get(name), binary)
        if arm in profiles.DEFAULT_ARMS:
            first, invalid = paired.public_cases(task)
            case = invalid if name == "invalid" else first
            before = first.after if name == "repeat" else case.before
            expected = None if sample["invalid_input"] else case.after
            result[0].update(
                example=name, args=case.args, relative_root=case.relative, directories=case.directories,
                files={k: v.decode() for k, v in before.items()},
                expect="reject unchanged" if expected is None else "success",
                writes={k: v.decode() for k, v in (expected or {}).items() if before.get(k) != v},
                outside_changed=sample["outside_changed"],
            )
        issues.extend(result)
    return issues


def environment(binary):
    bash = subprocess.check_output(["/bin/bash", "-c", 'echo "$BASH_VERSION"'], text=True).strip()
    version = subprocess.check_output(["/usr/bin/sw_vers", "-productVersion"], text=True).strip() \
        if sys.platform == "darwin" else os.uname().release
    return dict(os=version, bash=bash, python=sys.version.split()[0],
                binary_sha256=sha(Path(binary).read_bytes()))


def prepare(row, folder, env):
    from run import prompt
    if set(row) - {*FIELDS, "script", "skill", "repairs", "delivery", "freeze", "history", "replay_initial"}:
        raise ValueError("Unknown joint trial fields")
    if "replay_initial" in row and (row["delivery"] != "run" or row["replay_initial"] is not True):
        raise ValueError("First attempts are only replayed after freezing")
    if (row["arm"] not in profiles.ARMS or row["feedback"] not in ("static", "public")
            or row["delivery"] not in ("check", "run") or "revision" in row):
        raise ValueError("Bad joint trial")
    skill = folder / "skill.md" if "skill" in row else None
    message = prompt(row["task"], "bash", row["arm"], skill)
    sources = [folder / "script.sh"]
    sources.extend(folder / f"repair{i}.sh" for i in range(len(row.get("repairs", []))))
    hashes = [sha(p.read_bytes()) for p in sources]
    history = row.get("history", [])
    verify(row, history)
    checking = row["delivery"] == "check"
    if len(history) != len(sources) - int(checking) or len(set(hashes)) != len(hashes):
        raise ValueError("Missing or repeated versions")
    if checking:
        if ("freeze" in row or (history and accepted(history[-1]))
                or len(history) >= profiles.attempt_limit(row["arm"])):
            raise ValueError("Already frozen")
    elif row.get("freeze") != receipt(history):
        raise ValueError("Missing or changed joint receipt")
    stamp = sha(message.encode())
    for pair, digest in zip(history, hashes):
        local = pair[sys.platform]
        if (local["script_sha256"] != digest or local["prompt_sha256"] != stamp
                or local["environment"] != env):
            raise ValueError("Source, prompt or target changed since check")
    info = {k: row[k] for k in (*FIELDS, "skill") if k in row}
    info.update(platform=sys.platform, phase=row["delivery"], environment=env,
                prompt_sha256=stamp, script_sha256=hashes[-1])
    return info, skill, sources


def evaluate(rows, binary):
    from delivery import diagnose, summarize_delivery
    from run import grade
    index(rows)
    if len({r["delivery"] for r in rows}) != 1:
        raise ValueError("Keep feedback separate from private execution")
    env = environment(binary)
    # Verify the whole batch before any public example or private execution.
    batch = [prepare(r, Path("candidates") / str(i), env) for i, r in enumerate(rows)]
    for row, (info, skill, sources) in zip(rows, batch):
        arm = row["arm"]
        history = row.get("history", [])
        script = sources[-1]

        def score(path, **options):
            trial = grade(row["task"], path, arm, row["model"], row["repetition"],
                          binary, skill=skill, **options)
            if trial["script_sha256"] != sha(path.read_bytes()) or trial["prompt_sha256"] != info["prompt_sha256"]:
                raise ValueError("Scored different bytes")
            return trial

        if row["delivery"] == "check":
            source = script.read_bytes()
            issues = diagnose(binary, arm, source)
            if not issues and row["feedback"] == "public":
                issues = public_issues(source, row["task"], arm, score, script, binary)
            yield dict(info, prior=receipt(history), issues=issues)
            continue

        complete = accepted(history[-1])
        result = dict(info, delivered=complete, freeze=row["freeze"])
        # The optional first-attempt replay is separately reviewed and
        # requested. It never contributes to delivery or repair selection.
        if row.get("replay_initial") and not accepted(history[0]):
            initial = score(sources[0])
            if not initial.get("blocked"):
                initial["outcome"] = dict(summarize_delivery(dict(initial, phase="run", delivered=True)))
            result["initial"] = initial
        if complete:
            result.update(score(script))
            if result.get("blocked") or result.get("preflight_issues"):
                raise ValueError("Guest gate changed after freeze")
            result["outcome"] = dict(summarize_delivery(result))
            if arm not in profiles.BASELINES:
                result["audit"] = score(script, audit_cli=True, deny_tools=arm in profiles.RESTRICTED)
        yield result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for field in ("manifest", "linux", "darwin", "output"):
        parser.add_argument(field, type=Path)
    args = parser.parse_args()

    def read(path):
        return [json.loads(line) for line in path.read_text().splitlines()]

    frozen = list(merge(json.loads(args.manifest.read_text()), read(args.linux), read(args.darwin)))
    with args.output.open("x") as stream:
        json.dump(frozen, stream, indent=2)


if __name__ == "__main__":
    main()
