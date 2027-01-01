"""Offline preparation and replay of the public paired Bash study. Never runs candidates."""

import argparse
import csv
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path[:0] = [str(HERE), str(ROOT)]
from discovery import digest, key, require, verify_plan
from paired_evidence import WRITE_TARGETS
from portable import TASKS
from portable_refs import REFERENCES
from profiles import BASELINES, REQUESTED, STUDY_ARMS
from run import review_replays

STUDY = ROOT / "portable"
PLAN = STUDY / "plan.csv"
FOLLOWUP = STUDY / "requested" / "plan.csv"


def run_slot(args):
    """Run one planned session in a fresh directory. The key stays on the controller."""
    slots = table(FOLLOWUP if args.requested else PLAN)
    require(1 <= args.slot <= len(slots), "Slot outside plan")
    slot = slots[args.slot - 1]
    directory = args.out.resolve()
    command = ["bash", str(HERE / "run.sh"), "--run", "--out", str(directory),
               "--sdk", str(args.sdk.resolve()), "--key-file", str(args.key_file.resolve()),
               "--linux", str(args.linux.resolve()), "--mac", str(args.mac.resolve())]
    for field in ("arm", "task", "repetition", "model", "token_limit", "inventory_offset"):
        command.extend(["--" + field.replace("_", "-"), slot[field]])
    if slot["continue_on_length"] == "True":
        command.append("--continue-on-length")
    with directory.with_name(directory.name + ".log").open("xb") as log:
        return subprocess.run(command, stdout=log, stderr=subprocess.STDOUT).returncode


def table(path):
    with path.open(encoding="utf8") as stream:
        return list(csv.DictReader(stream))


def materialize(out, records):
    """Keep untrusted scripts as text until they enter a reviewed guest archive."""
    out.mkdir(mode=0o700)
    manifest = []
    for i, record in enumerate(records, 1):
        identity = dict(record)
        source = identity.pop("source")
        require(identity["arm"] in STUDY_ARMS and identity["task"] in TASKS, "Unknown condition")
        name = f"submission-{i}.sh"
        (out / name).write_bytes(source.encode())
        row = dict(identity, script=name)
        manifest.extend(review_replays([row]))
        if row["arm"] not in BASELINES and row["task"] in WRITE_TARGETS:
            manifest.append(dict(row, audit_cli=True, refuse_target=True))
    (out / "review.json").write_text(json.dumps(manifest, indent=2) + "\n")


def references(out):
    materialize(out, [dict(model="reference", arm=arm, task=task, repetition=1,
                           outcome="submitted", source=script)
                      for arm, tasks in REFERENCES.items() for task, script in tasks.items()])


def check_sources(sessions, records):
    verify_plan(FOLLOWUP if all(r["arm"] == REQUESTED for r in sessions) else PLAN, sessions)
    expected = {key(row): row for row in sessions if row["script_sha256"]}
    for record in records:
        row = expected.pop(key(record), None)
        require(row is not None and row["outcome"] == record["outcome"], "Unexpected candidate")
        require(digest(record["source"].encode()) == row["script_sha256"], "Candidate changed")
    require(not expected, "Candidate omitted")


def archive(folder, out):
    manifest = json.loads((folder / "review.json").read_text())
    records = []
    for row in manifest:
        if row.get("audit_cli"):
            continue
        source = (folder / row["script"]).read_bytes().decode()
        records.append(dict(model=row["model"], task=row["task"], arm=row["arm"],
                            repetition=row["repetition"], outcome=row["outcome"], source=source))
    check_sources(table(folder / "sessions.csv"), records)
    with out.open("x", encoding="utf8") as stream:
        json.dump(records, stream, indent=2, ensure_ascii=False)
        stream.write("\n")


def replay(folder, out):
    sessions = table(folder / "sessions.csv")
    records = json.loads((folder / "submissions.json").read_text(encoding="utf8"))
    check_sources(sessions, records)
    materialize(out, records)
    shutil.copyfile(folder / "sessions.csv", out / "sessions.csv")


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="operation", required=True)
    live = sub.add_parser("run", help="Make paid model requests for one 1-based slot")
    live.add_argument("slot", type=int)
    live.add_argument("--requested", action="store_true", help="Use the separate follow-up plan")
    for name in ("sdk", "key-file", "linux", "mac", "out"):
        live.add_argument("--" + name, type=Path, required=True)
    ref = sub.add_parser("references")
    ref.add_argument("out", type=Path)
    for name in ("archive", "replay"):
        op = sub.add_parser(name)
        op.add_argument("folder", type=Path)
        op.add_argument("out", type=Path)
    args = parser.parse_args()
    if args.operation == "run":
        sys.exit(run_slot(args))
    elif args.operation == "references":
        references(args.out)
    elif args.operation == "archive":
        archive(args.folder, args.out)
    else:
        replay(args.folder, args.out)


if __name__ == "__main__":
    main()
