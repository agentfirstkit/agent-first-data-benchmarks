"""Build guest-only manifests. Never invoke generated scripts on the host."""

import argparse
from collections import Counter
import json
import os
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
from paired_refs import bash_references
from portable_refs import WITH_AFDATA
from robust import EXTERNAL, completed_session, planned_slots, save, sha, study_limits
from robust_cases import TASKS, variants


def controls():
    refs = {**bash_references(), **WITH_AFDATA,
        "ensure_alerts": 'afdata set "$1/monitor.toml" /delivery/alerts/enabled --require-type boolean --json true',
        "start_alerts": 'afdata set "$1/monitor.toml" /delivery/alerts/enabled --expect /delivery/alerts/enabled --equals-json false --json true',
        "join_parts": '''cd -- "$1" || exit 1
[[ -f first.bin && -f second.bin && ! -e bundle.bin ]] || exit 1
cat first.bin second.bin >bundle.bin''',
        "ensure_limit": 'afdata set "$1/engine.json" /limits/workers --require-type integer --json 12',
        "stop_capture": 'afdata set "$1/recording.yaml" /audio/capture --expect /audio/capture --equals-json true --json false',
        "select_zone": '''cd -- "$1" || exit 1
profile=$(afdata read --raw context.json /profile --require-type string) || exit 1
case $profile in
    '"hold"') exit 0 ;;
    '"home"') zone=local ;;
    '"away"') zone=edge ;;
    *) exit 1 ;;
esac
afdata set client.json /network/zone --require-type string --text "$zone"''',
        "csv_report": '''set -eo pipefail
cd -- "$1" || exit 1
afdata query jobs.csv --require-column id --require-column state --require-column title --where /state --equals-text ready --field id --at /id --field title --at /title --replace --output-file ready.json''',
        "tsv_edit": '''cd -- "$1" || exit 1
path=$(afdata path --raw -- "$2" state) || exit 1
afdata set jobs.tsv "$path" --id-at "" --id-field id --require-type string --text done'''}
    if refs.keys() != TASKS.keys():
        raise ValueError("Incomplete reference coverage")
    for i, (task, source) in enumerate(sorted(refs.items()), 1):
        yield i, task, "portable_afdata", "control", source.encode()


def candidates(directory, first, last):
    frozen = json.loads((directory / "plan.json").read_bytes())
    model = frozen["model"]
    for slot in frozen["slots"]:
        number, task = slot["slot"], slot["task"]
        if not first <= number <= last or task in EXTERNAL:
            continue
        path = directory / f"slot-{number:03d}"
        info = completed_session(path)
        if any(info[k] != v for k, v in slot.items()) or info["model"] != model:
            raise ValueError(f"Unexpected identity {number}")
        if not info.get("script_sha256"):
            continue
        source = (path / "solution.sh").read_bytes()
        if sha(source) != info["script_sha256"]:
            raise ValueError(f"Changed submission {number}")
        arm = "portable_unix" if slot["condition"] == "unix" else "portable_afdata"
        yield number, task, arm, model, source


def materialize(folder, rows, audit, keys_only=False, with_keys=False, audit_all=False):
    manifest = []
    folder.mkdir(mode=0o700)
    for index, (number, task, arm, model, source) in enumerate(rows, 1):
        if keys_only and not any(variants(task, keys_only=True)):
            continue
        name = ("control" if model == "control" else "submission") + f"-{index:04d}.sh"
        (folder / name).write_bytes(source)
        row = dict(task=task, arm=arm, model=model, repetition=1, slot=number,
                   robust=True, keys_only=keys_only, with_keys=with_keys, script=name, script_sha256=sha(source))
        manifest.append(row)
        if audit and arm != "portable_unix" and (audit_all or b"afdata" in source):
            manifest.append(dict(row, robust=False, audit_cli=True))
    save(folder / "review.json", manifest)
    print("Review manifest", len(manifest), "rows")


def aligned_plans(directories):
    """Everything except the routed model must match across a comparison."""
    seen = set()
    reference = None
    for directory in directories:
        frozen = json.loads((directory / "plan.json").read_bytes())
        model = frozen.pop("model")
        frozen.update(study_limits(frozen))
        if model in seen or (reference is not None and frozen != reference):
            raise ValueError("Expected distinct models with identical frozen study inputs")
        seen.add(model)
        reference = frozen
        yield directory, model


def ready(directories, previous, first, last):
    covered = {}
    for path in previous:
        for item in json.loads(path.read_bytes()):
            covered[item["model"], item["slot"]] = item["script_sha256"]
    for directory, model in aligned_plans(directories):
        for row in planned_slots(json.loads((directory / "plan.json").read_bytes())):
            slot = row["slot"]
            if not first <= slot <= last or row["task"] in EXTERNAL:
                continue
            folder = directory / f"slot-{slot:03d}"
            try:
                info = completed_session(folder)
            except (FileNotFoundError, ValueError):
                # A concurrent sample may still be writing its first or final receipt.
                continue
            if (model, slot) in covered:
                if covered[model, slot] != info.get("script_sha256"):
                    raise ValueError(f"Changed previously packaged slot {slot}")
                continue
            yield from candidates(directory, slot, slot)


def summarize(paths):
    for path in paths:
        groups, failures = Counter(), Counter()
        for line in path.read_text().splitlines():
            row = json.loads(line)
            for case in row["cases"]:
                group = case.get("suite", "audit")
                groups[group] += 1
                if case["verdict"] != "pass":
                    failures[row["task"], group, case["verdict"]] += 1
        print(path.name, dict(groups), sum(failures.values()), "failures")
        print(failures.most_common(16))


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("op", choices=("controls", "package", "keys", "batch", "summary", "count"))
    parser.add_argument("paths", type=Path, nargs="*")
    parser.add_argument("--previous", type=Path, nargs="*", default=[])
    parser.add_argument("--with-keys", action="store_true", help="Include escaped keys in the control replay")
    parser.add_argument("--first", type=int, default=1)
    parser.add_argument("--last", type=int, default=123)
    args = parser.parse_args()
    if args.with_keys and args.op != "controls":
        parser.error("--with-keys requires controls")
    if args.op == "controls":
        materialize(args.paths[0], controls(), False, with_keys=args.with_keys)
    elif args.op == "batch":
        if len(args.paths) < 2:
            parser.error("batch needs one or more run directories and a new output directory")
        rows = ready(args.paths[:-1], args.previous, args.first, args.last)
        materialize(args.paths[-1], rows, True, with_keys=True)
    elif args.op == "package":
        materialize(args.paths[1], candidates(args.paths[0], args.first, args.last), True)
    elif args.op == "keys":
        rows = [*controls(), *candidates(args.paths[0], args.first, args.last)]
        materialize(args.paths[1], rows, False, keys_only=True)
    elif args.op == "count":
        total = Counter()
        for task in sorted(TASKS):
            counts = Counter(kind for kind, _ in variants(task))
            total.update(counts)
            print(task, dict(counts))
        print(dict(total))
    else:
        summarize(args.paths)


if __name__ == "__main__":
    main()
