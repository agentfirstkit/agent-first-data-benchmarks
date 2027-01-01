"""Combine disjoint or successive batches of public checks before final freeze."""

import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import joint


def combine(batches):
    submissions = {}
    for batch in batches:
        for identity, row in joint.index(batch).items():
            history = row["history"]
            joint.verify(row, history)
            if (row["delivery"] != "run" or "replay_initial" in row or not history
                    or row["freeze"] != joint.receipt(history)
                    or len(row.get("repairs", [])) + 1 != len(history)):
                raise ValueError("Expected public check receipts")
            versions = submissions.setdefault(identity, {})
            if len(history) in versions:
                raise ValueError("Duplicate attempt")
            versions[len(history)] = row
    for versions in submissions.values():
        if max(versions) != len(versions):
            raise ValueError("Missing intermediate batch")
        last = versions[len(versions)]
        for n, row in versions.items():
            if (row["history"] != last["history"][:n] or row["script"] != last["script"]
                    or row.get("repairs", []) != last.get("repairs", [])[:n - 1]):
                raise ValueError("Divergent check histories")
        yield last


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("checks", type=Path, nargs="+")
    args = parser.parse_args()
    rows = list(combine(json.loads(p.read_text(encoding="utf-8")) for p in args.checks))
    with args.output.open("x", encoding="utf-8") as stream:
        json.dump(rows, stream, indent=2)


if __name__ == "__main__":
    main()
