"""Build manifests and completion prompts from reviewed local samples.
This controller never executes responses, imports private cases or contacts a provider.
"""

import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import joint
import profiles


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def save(path, obj):
    with path.open("x", encoding="utf-8") as stream:
        json.dump(obj, stream, indent=2, ensure_ascii=False)


def identity(job, feedback):
    card = {"current": None, "previous": "previous.md", "alternate": "alternate.md"}[job["card"]]
    return dict(model=job["route"], task=job["task"], arm=job["arm"], repetition=job["repetition"],
                feedback=feedback, **({"skill": card} if card else {}))


def verified(directory, job, reviewed):
    name = job["id"]
    source = directory / (name + ".sh")
    result = read(directory / (name + ".json"))
    if result["id"] != name or result["prompt_sha256"] != job["prompt_sha256"]:
        raise ValueError("Inconsistent provider record")
    if "script_sha256" not in result:
        return None
    digest = joint.sha(source.read_bytes())
    if reviewed.get(name) == "withheld":
        return None
    if digest != result["script_sha256"] or reviewed.get(name) != digest:
        raise ValueError("Missing safety review or changed script: " + name)
    return source.name


def submit(directory, plan, reviewed, feedback, frozen):
    rows = []
    for job in plan["jobs"]:
        row = identity(job, feedback)
        filename = verified(directory, job, reviewed)
        if filename:
            if frozen:
                previous = frozen[joint.key(row)]
                row = joint.revise(previous, filename)
                # A repeated answer still consumes its generation budget. It
                # cannot change the outcome or start another verification.
                digest = reviewed[job["id"]]
                if any(h["linux"]["script_sha256"] == digest for h in previous["history"]):
                    continue
            else:
                row.update(script=filename, delivery="check")
            rows.append(row)
    if rows:
        joint.index(rows)
    return rows


def revisions(directory, plan, frozen, feedback):
    jobs = []
    for job in plan["jobs"]:
        row = frozen.get(joint.key(identity(job, feedback)))
        if not row or joint.accepted(row["history"][-1]):
            continue
        history = row["history"]
        joint.verify(row, history)
        if row["freeze"] != joint.receipt(history):
            raise ValueError("Bad freeze")
        if len(history) >= profiles.attempt_limit(job["arm"]):
            continue
        if job["arm"] in profiles.DEFAULT_ARMS:
            entries = [row["script"], *row.get("repairs", [])]
            if len(entries) != len(history):
                raise ValueError("Incomplete session")
            messages = [dict(role="user", content=job["prompt"])]
            for filename, checks in zip(entries, history):
                prior = (directory / filename).read_bytes()
                if (joint.sha(prior) != checks["linux"]["script_sha256"]
                        or job["prompt_sha256"] != checks["linux"]["prompt_sha256"]):
                    raise ValueError("Changed previous answer or task")
                reasons = {system: check["issues"] for system, check in checks.items()}
                messages.extend([
                    dict(role="assistant", content=prior.decode("utf-8")),
                    dict(role="user", content="Platform diagnostics:\n" + json.dumps(reasons)
                         + "\nReturn the corrected complete Bash script only."),
                ])
            name = job["id"] + "r" + str(len(history))
            # A duplicate or incomplete generation consumes its slot without
            # replacing the last reviewed version or starting another request.
            if not (directory / (name + ".json")).exists():
                jobs.append(dict(job, id=name, messages=messages, prompt_sha256=joint.receipt(messages)))
            continue
        source = (directory / (row.get("repairs") or [row["script"]])[-1]).read_bytes()
        pair = history[-1]
        if joint.sha(source) != pair["linux"]["script_sha256"] or job["prompt_sha256"] != pair["linux"]["prompt_sha256"]:
            raise ValueError("Wrong correction input")
        reasons = {name: result["issues"] for name, result in pair.items()}
        message = (job["prompt"] + "\nPrevious submission:\n" + source.decode("utf-8")
                   + "\nPlatform diagnostics:\n" + json.dumps(reasons)
                   + "\nReturn the corrected complete Bash script only.")
        jobs.append(dict(job, id=job["id"] + "r" + str(len(history)), prompt=message,
                         prompt_sha256=joint.sha(message.encode())))
    return dict(plan, jobs=jobs)


def probes(directory, frozen):
    """Audit every accepted tool submission again without revisiting selection."""
    for row in frozen.values():
        history = row["history"]
        joint.verify(row, history)
        if row["delivery"] != "run" or row["freeze"] != joint.receipt(history):
            raise ValueError("Expected frozen submissions")
        if row["arm"] in profiles.BASELINES or not joint.accepted(history[-1]):
            continue
        script = (row.get("repairs") or [row["script"]])[-1]
        if joint.sha((directory / script).read_bytes()) != history[-1]["linux"]["script_sha256"]:
            raise ValueError("Frozen source changed before probing")
        trial = {k: row[k] for k in ("model", "task", "arm", "repetition", "skill") if k in row}
        yield dict(trial, script=script, audit_cli=True, deny_tools=row["arm"] in profiles.RESTRICTED)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("submit", "revisions", "freeze", "probe"))
    parser.add_argument("directory", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--feedback", choices=("static", "public"), default="public")
    parser.add_argument("--reviewed", type=Path, help="Approved {job id: source SHA-256} from safety review")
    parser.add_argument("--plan", default="plan.json")
    parser.add_argument("--frozen", type=Path)
    parser.add_argument("--repaired", type=Path)
    parser.add_argument("--replay-initial", action="store_true", help="Evaluate safety-reviewed first attempts separately after freeze")
    args = parser.parse_args()
    plan = read(args.directory / args.plan)
    frozen = joint.index(read(args.frozen)) if args.frozen else {}
    if args.action == "probe":
        if not frozen:
            parser.error("Missing frozen submissions")
        data = list(probes(args.directory, frozen))
    elif args.action == "submit":
        if not args.reviewed:
            parser.error("Provide the reviewed source hashes")
        data = submit(args.directory, plan, read(args.reviewed), args.feedback, frozen)
    elif args.action == "revisions":
        if not frozen:
            parser.error("Missing frozen checks")
        data = revisions(args.directory, plan, frozen, args.feedback)
    else:
        if not frozen:
            parser.error("Missing frozen checks")
        if args.repaired:
            for k, updated in joint.index(read(args.repaired)).items():
                if updated["history"][:-1] != frozen[k]["history"]:
                    raise ValueError("Broken revision chain")
                frozen[k] = updated
        reviewed = read(args.reviewed) if args.reviewed else {}
        data = []
        for job in plan["jobs"]:
            identity_key = joint.key(identity(job, args.feedback))
            row = frozen.pop(identity_key, None)
            result = read(args.directory / (job["id"] + ".json"))
            if not row:
                if result.get("script_sha256") and reviewed.get(job["id"]) != "withheld":
                    raise ValueError("Missing reviewed job " + job["id"])
                continue
            joint.verify(row, row["history"])
            first = row["history"][0]["linux"]
            if first["script_sha256"] != result["script_sha256"] or first["prompt_sha256"] != job["prompt_sha256"]:
                raise ValueError("Wrong initial answer or prompt")
            if row["freeze"] != joint.receipt(row["history"]):
                raise ValueError("Invalid freeze")
            if args.replay_initial:
                row["replay_initial"] = True
            data.append(row)
        if frozen:
            raise ValueError("Extra submissions")
    save(args.output, data)


if __name__ == "__main__":
    main()
