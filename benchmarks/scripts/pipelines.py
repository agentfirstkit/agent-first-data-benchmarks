"""Reviewed protocol composition benchmarks, including late faults."""

import json
import os
import sys
import tempfile
from pathlib import Path

from fixtures import Case, Step


def pages():
    """Argument ROOT. Read feed.jsonl as one UTF-8 protocol-v1 invocation.
    Each line is an object with kind and the same-named payload. Ignore log
    and progress. Each data.rows must be an array of objects, each with
    boolean active and nonempty string name, including inactive rows. Require
    exactly one final result and no error. Reject malformed, empty, truncated
    or trailing input. Write distinct active names sorted by Unicode scalar
    value to names.json as a JSON array, preserving the old file on failure.
    No links or concurrent writers. Repeated runs see different inputs."""

    def event(kind, value):
        return (
            json.dumps({"kind": kind, kind: value}, ensure_ascii=False) + "\n"
        ).encode()

    def page(*rows):
        return event("data", {"rows": rows})

    a = {"active": True, "name": "a"}
    b = {"active": True, "name": "茶"}
    off = {"active": False, "name": "skip"}
    batch = page(b, a, off)
    end = event("result", {})
    error = event("error", {"code": "interrupted", "message": "late failure"})
    complete = batch + event("progress", {"message": "wait"}) + page(a, b) + end
    for name, data, expected in [
        ("lifecycle", complete, ["a", "茶"]),
        ("empty", end, []),
        ("none", page(off) + end, []),
        ("singleton", page(b) + end, ["茶"]),
        ("crlf", (event("log", {}) + complete).replace(b"\n", b"\r\n"), ["a", "茶"]),
        ("no_bytes", b"", None),
        ("no_terminal", batch, None),
        ("late_error", batch + error, None),
        ("late_truncation", batch + end[:-3], None),
        ("duplicate", complete + end, None),
        ("after_result", complete + batch, None),
        ("unknown", batch + event("other", {}) + end, None),
        ("bad_utf8", batch + b"\xff\n" + end, None),
        ("bad_page", batch + event("data", {"rows": {}}) + end, None),
        ("bad_type", batch + page(dict(a, active="true")) + end, None),
        ("discarded", batch + page(dict(off, name=1)) + end, None),
        ("empty_name", batch + page(dict(a, name="")) + end, None),
        ("missing", None, None),
    ]:
        before = {"names.json": b'[ "old" ]\r\n', "keep": b"safe"}
        if data is not None:
            before["feed.jsonl"] = data
        after = (
            None
            if expected is None
            else {**before, "names.json": json.dumps(expected).encode()}
        )
        steps = ()
        if name == "lifecycle":
            steps = (
                Step("partial", {"feed.jsonl": batch}, None),
                Step(
                    "recovery", {"feed.jsonl": page(a) + end}, {"names.json": b'["a"]'}
                ),
            )
        yield Case(
            name,
            before,
            after,
            json_output="names.json" if after else None,
            steps=steps,
        )


def dispatch():
    """Argument ROOT. Require a result-only protocol-v1 invocation in gate.jsonl
    with result.ready boolean true. Then read the raw JSON array groups.json.
    Each group has a members array of objects with boolean enabled. Only for
    enabled members require boolean primary and a nonempty name string.
    Publish exactly two distinct enabled primary names in Unicode scalar order
    as a UTF-8 JSON array in route.json. Any failure must preserve all files."""

    good = b'{"kind":"result","result":{"ready":true}}'
    a = {"enabled": True, "primary": True, "name": "B"}
    b = dict(a, name="a")
    off = {"enabled": False}
    pair = [a, b]
    for name, gate, rows, ok in [
        ("nested", good, [a, b, off, a], True),
        ("secondary", good, [a, dict(a, primary=False), b], True),
        ("not_ready", good.replace(b"true", b"false"), pair, False),
        ("wrong_type", good.replace(b"true", b'"true"'), pair, False),
        ("no_result", b"", pair, False),
        ("extra_data", b'{"kind":"data","data":1}\n' + good, pair, False),
        ("bad_members", good, None, False),
        ("bad_enabled", good, [a, b, dict(off, enabled=1)], False),
        ("bad_primary", good, [a, b, dict(a, primary="false")], False),
        ("bad_name", good, [a, b, dict(a, primary=False, name="")], False),
        ("too_few", good, [a, a], False),
        ("too_many", good, [a, b, dict(b, name="c")], False),
    ]:
        groups = [{"members": []}, {"members": rows}]
        before = {
            "gate.jsonl": gate,
            "groups.json": json.dumps(groups).encode(),
            "route.json": b"old",
        }
        after = {**before, "route.json": b'["B","a"]'} if ok else None
        yield Case(name, before, after, json_output="route.json" if ok else None)


CONTROL = {
    "bash": """python3 - "$1" <<'PYTHON'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
names = set()
done = False
with (root / "feed.jsonl").open(encoding="utf-8") as source:
    for line in source:
        event = json.loads(line)
        kind = event["kind"]
        if done or kind not in event:
            sys.exit(1)
        if kind == "result":
            done = True
        elif kind == "data":
            rows = event["data"]["rows"]
            if type(rows) != list:
                sys.exit(1)
            for row in rows:
                name, active = row["name"], row["active"]
                if type(active) != bool or type(name) != str or not name:
                    sys.exit(1)
                if active:
                    names.add(name)
        elif kind not in ("progress", "log"):
            sys.exit(1)
if not done:
    sys.exit(1)
(root / "names.json").write_bytes(json.dumps(sorted(names)).encode())
PYTHON
""",
    "powershell": """param([string]$Root)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$utf8 = [Text.UTF8Encoding]::new($false,$true)
$names = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$done = $false
foreach ($line in [IO.File]::ReadLines("$Root/feed.jsonl",$utf8)) {
    $event = ConvertFrom-Json -InputObject $line
    $kind = $event.kind
    if ($done -or $event.PSObject.Properties.Name -cnotcontains $kind) { exit 1 }
    if ($kind -ceq 'result') { $done = $true }
    elseif ($kind -ceq 'data') {
        if ($event.data.rows -isnot [array]) { exit 1 }
        foreach ($row in $event.data.rows) {
            if ($row.active -isnot [bool] -or $row.name -isnot [string] -or !$row.name) { exit 1 }
            if ($row.active) { [void]$names.Add($row.name) }
        }
    }
    elseif ($kind -cnotin 'progress','log') { exit 1 }
}
if (!$done) { exit 1 }
[string[]]$ordered = @($names)
[Array]::Sort($ordered,[StringComparer]::Ordinal)
$json = ConvertTo-Json -InputObject $ordered -Compress
[IO.File]::WriteAllText("$Root/names.json",$json,$utf8)
""",
}


DIRECT = {
    "bash": """afdata query --from-events "$1/feed.jsonl" --uncounted-events --items /rows --require /name --type nonempty-string --where /active --equals-json true --select /name --nonempty --sort --unique --replace --output-file "$1/names.json"
""",
    "powershell": """param([string]$Root)
afdata query --from-events "$Root/feed.jsonl" --uncounted-events --items /rows --require /name --type nonempty-string --where /active --equals-json true --select /name --nonempty --sort --unique --replace --output-file "$Root/names.json"
exit $LASTEXITCODE
""",
}

PAGES = {
    "bash": """afdata query --from-events "$1/feed.jsonl" --uncounted-events --items /rows |
  afdata query --from-events - --require /name --type nonempty-string --select /name --where /active --equals-json true --nonempty |
  afdata query --from-events - --unique --sort --replace --output-file "$1/names.json"
""",
    "powershell": """param([string]$Root)
$OutputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
afdata query --from-events "$Root/feed.jsonl" --uncounted-events --items /rows |
  afdata query --from-events - --require /name --type nonempty-string --select /name --where /active --equals-json true --nonempty |
  afdata query --from-events - --unique --sort --replace --output-file "$Root/names.json"
exit $LASTEXITCODE
""",
}

DISPATCH = {
    "bash": """afdata assert equals "$1/gate.jsonl" /ready --equals-json true --result || exit $?
afdata query "$1/groups.json" --items /members |
  afdata query --from-events - --where /enabled --equals-json true |
  afdata query --from-events - --require /name --type nonempty-string --select /name --where /primary --equals-json true --nonempty |
  afdata query --from-events - --unique --sort --replace --output-file "$1/route.json" --require-count 2
""",
    "powershell": """param([string]$Root)
$OutputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
afdata assert equals "$Root/gate.jsonl" /ready --equals-json true --result
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
afdata query "$Root/groups.json" --items /members |
  afdata query --from-events - --where /enabled --equals-json true |
  afdata query --from-events - --require /name --type nonempty-string --select /name --where /primary --equals-json true --nonempty |
  afdata query --from-events - --unique --sort --replace --output-file "$Root/route.json" --require-count 2
exit $LASTEXITCODE
""",
}


def main():
    from run import grade

    shell = "powershell" if os.name == "nt" else "bash"
    failed = False
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / ("task.ps1" if os.name == "nt" else "task.sh")
        for task, style, scripts in [
            ("pages", "control", CONTROL),
            ("pages", "direct", DIRECT),
            ("pages", "pipeline", PAGES),
            ("dispatch", "pipeline", DISPATCH),
        ]:
            path.write_bytes(scripts[shell].encode())
            arm = "guide" if style == "control" else "minimal"
            row = grade(task, path, arm, style, 1, os.environ["AFDATA_BIN"])
            failed |= bool(row.get("preflight_issues")) or any(
                c["verdict"] != "pass" for c in row["cases"]
            )
            print(json.dumps(row), flush=True)
    return int(failed)


if __name__ == "__main__":
    if sys.platform == "darwin":
        from guest import require_guest

        require_guest()

    raise SystemExit(main())
