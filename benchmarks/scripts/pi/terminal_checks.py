"""Executed only in a fresh offline grading guest. No agent program is imported."""

from contextlib import redirect_stdout
from io import StringIO
import json
from pathlib import Path
import sys


def inspect_merge():
    import pyarrow as pa
    import pyarrow.parquet as parquet
    import csv

    root = Path("/data")
    a = json.loads((root / "source_a/users.json").read_bytes())
    with (root / "source_b/users.csv").open(newline="") as stream:
        b = list(csv.DictReader(stream))
    c = parquet.read_table(root / "source_c/users.parquet").to_pylist()
    sources = {}
    for rows, label, keys in (
        (a, "source_a", ("id", "full_name", "email", "registration_date")),
        (b, "source_b", ("user_id", "name", "email_address", "created_at")),
        (c, "source_c", ("userId", "userName", "email", "joined")),
    ):
        for row in rows:
            uid = int(row[keys[0]])
            fields = sources.setdefault(uid, {})
            for field, key in zip(("name", "email", "created_date"), keys[1:]):
                fields.setdefault(field, {})[label] = str(row[key])

    users, conflicts = {}, {}
    for uid, fields in sources.items():
        users[uid] = {}
        for name, values in fields.items():
            selected = next(iter(values.values()))
            users[uid][name] = selected
            if len(set(values.values())) > 1:
                conflicts[uid, name] = (values, selected)

    table = parquet.read_table("/app/merged_users.parquet")
    rows = table.to_pylist()
    actual = {row["user_id"]: {k: row[k] for k in ("name", "email", "created_date")} for row in rows}
    report = json.loads(Path("/app/conflicts.json").read_bytes())
    items = report["conflicts"]
    # Status is optional in the prompt. Check the three mandatory fields.
    core = [x for x in items if x["field"] != "status"]
    seen = {(x["user_id"], x["field"]): (x["values"], x["selected"]) for x in core}
    return dict(all_users=len(rows) == len(users) and actual == users,
                integer_ids=pa.types.is_integer(table.schema.field("user_id").type),
                all_conflicts=seen == conflicts and len(core) == len(conflicts)
                and type(report["total_conflicts"]) is int and report["total_conflicts"] == len(items)
                and all(type(x["user_id"]) is int for x in items),
                required_conflicts=len(conflicts), reported_core_conflicts=len(core))


def metrics():
    from tests.test_outputs import _plan_metrics
    reports = []
    for i in (1, 2):
        data = _plan_metrics(f"/app/task_file/input_data/requests_bucket_{i}.jsonl",
                             f"/app/task_file/output_data/plan_b{i}.jsonl")
        reports.append({k: data[k] for k in ("cost", "pad_ratio", "p95_latency_ms", "sequential_timecost")})
    return reports


class Recorder:
    def __init__(self):
        self.checks = {}

    def pytest_runtest_logreport(self, report):
        if report.when == "call":
            self.checks[report.nodeid.split("::")[-1]] = report.passed


def main(task):
    sys.path[:0] = ["/opt/arrow", "/opt/tests", "/"]
    import pytest
    merge = task == "multi-source-data-merger"
    recorder = Recorder()
    with redirect_stdout(StringIO()) as output:
        result = pytest.main(["-q", "-p", "no:cacheprovider", "/tests/test_outputs.py"],
                             plugins=[recorder])
    if result not in (0, 1) or len(recorder.checks) != (3 if merge else 6):
        raise RuntimeError(output.getvalue()[-1800:])
    try:
        detail = inspect_merge() if merge else metrics()
    except Exception as exc:
        detail = dict(unavailable=type(exc).__name__)
    print(json.dumps(dict(checks=recorder.checks, detail=detail), allow_nan=False))


if __name__ == "__main__":
    main(sys.argv[1])
