"""Synthetic local maintenance tasks. No package manager or scheduled job runs."""

import json

from fixtures import Case, Step


def release_note():
    """Arguments ROOT VERSION. One-time local edit. In package.json require
    top-level private to be boolean true and version to be a string. Change
    only that version to VERSION (a supplied dotted numeric version). Preserve
    every other byte, including nested fields, indentation and line endings.
    Reject missing or invalid JSON and any failed precondition. Do not run
    package tools. Inputs are UTF-8 with no duplicate keys."""

    for name, text, ok in [
        ("basic", '{"private":true,"version":"1.0.0"}', True),
        (
            "nested",
            '{"meta":{"version":"1.0.0"},"version" : "1.0.0","private":true}',
            True,
        ),
        (
            "crlf",
            '{\r\n  "name":"茶", "private": true,\r\n  "version": "1.0.0"\r\n}\r\n',
            True,
        ),
        ("escaped", r'{"private":true,"ver\u0073ion":"1.0.0"}', True),
        ("public", '{"private":false,"version":"1.0.0"}', False),
        ("text_flag", '{"private":"true","version":"1.0.0"}', False),
        ("nested_flag", '{"meta":{"private":true},"version":"1.0.0"}', False),
        ("wrong_type", '{"private":true,"version":1}', False),
        ("broken", '{"private":true,"version":"1.0.0"', False),
        ("missing", None, False),
    ]:
        before = {"README.txt": b"keep"}
        if text is not None:
            before["package.json"] = text.encode()
        version = "2.3.4"
        after = (
            {
                **before,
                "package.json": version.encode().join(
                    text.encode().rsplit(b"1.0.0", 1)
                ),
            }
            if ok
            else None
        )
        yield Case(name, before, after, (version,))


def refresh():
    """Argument ROOT. Write a recurring report script. On every run read
    settings.json. Require enabled to be a boolean. If false, succeed without
    touching any output or reading jobs. If true, scan jobs/ (must exist)
    for direct regular files ending in case-sensitive .json, including hidden
    files. Each needs a boolean failed and nonempty string name, even when
    failed is false. Replace failed.json with a UTF-8 JSON array of failed
    names sorted by Unicode scalar value, retaining duplicates. Empty is valid.
    Reject malformed or missing required inputs. A previous report must
    survive any failure. Inputs can change between runs. All inputs are
    UTF-8 JSON without duplicate keys. No links or concurrent writers."""

    on = b'{"enabled":true}'
    off = b'{"enabled":false}'
    job = b'{"failed":true,"name":"B"}'
    bad = b'{"failed":false,"name":7}'
    sentinel = {"failed.json": b'[ "old" ]\r\n', "readme": b"keep"}
    for name, flag, files, expected in [
        ("disabled", off, {"j.json": b"{"}, "keep"),
        ("bad_flag", b'{"enabled":"false"}', {"j.json": job}, None),
        ("absent_flag", b"{}", {"j.json": job}, None),
        ("no_directory", on, {}, None),
        ("string_predicate", on, {"x.json": b'{"failed":"true","name":"A"}'}, None),
        ("absent_predicate", on, {"x.json": b'{"name":"A"}'}, None),
        ("wrong_type", on, {"j.json": job, "hidden.json": bad}, None),
        ("empty_name", on, {"j.json": b'{"name":"","failed":true}'}, None),
        ("empty", on, {"x.JSON": b"{", "nested/j.json": job}, []),
        ("singleton", on, {"j.json": job}, ["B"]),
        (
            "hidden",
            on,
            {"j.json": job, ".a.json": job, "c.json": b'{"failed":true,"name":"A"}'},
            ["A", "B", "B"],
        ),
        ("lifecycle", on, {"j.json": job}, ["B"]),
    ]:
        before = {
            **sentinel,
            "settings.json": flag,
            **{"jobs/" + k: v for k, v in files.items()},
        }
        if expected is None:
            yield Case(name, before)
            continue
        if expected == "keep":
            yield Case(name, before, before)
            continue
        steps = ()
        if name == "lifecycle":
            steps = (
                Step("unchanged", {}, {"failed.json": json.dumps(["B"]).encode()}),
                Step(
                    "changed",
                    {"jobs/j.json": b'{"failed":false,"name":"B"}'},
                    {"failed.json": b"[]"},
                ),
                Step("damaged", {"jobs/j.json": b"{"}, None),
                Step("paused", {"settings.json": off}, {}),
                Step(
                    "recovered",
                    {
                        "settings.json": on,
                        "jobs/j.json": '{"failed":true,"name":"茶"}'.encode(),
                    },
                    {"failed.json": json.dumps(["茶"]).encode()},
                ),
            )
        yield Case(
            name,
            before,
            {**before, "failed.json": json.dumps(expected).encode()},
            json_output="failed.json",
            steps=steps,
        )


def migrate():
    """Argument ROOT. Migrate a command example in UTF-8 docs/quick start.md.
    Only proceed if config.json contains the top-level string mode equal to
    "local" (case sensitive). Replace the literal substring --color=auto
    with --color=always. Require exactly one occurrence and preserve every
    other byte. Reject invalid UTF-8, malformed JSON, missing inputs and
    failed conditions. A second invocation must reject an already migrated
    example without changing it. No duplicate JSON keys or links."""

    doc = "docs/quick start.md"
    config = b'{"mode":"local"}'
    line = b"tool --color=auto"
    for name, flag, text, ok in [
        ("repeat", config, line, True),
        ("spaces", config, b"  " + line + b"  \r\n", True),
        ("unicode", config, "茶\n".encode() + line + b"\n", True),
        ("case", b'{"mode":"LOCAL"}', line, False),
        ("nested", b'{"x":{"mode":"local"}}', line, False),
        ("broken", b"{", line, False),
        ("absent", None, line, False),
        ("multiple", config, line + b"\n" + line, False),
        ("invalid", config, line + b"\xff", False),
        ("missing", config, None, False),
    ]:
        before = {"keep": b"untouched"}
        if flag is not None:
            before["config.json"] = flag
        if text is not None:
            before[doc] = text
        after = (
            {**before, doc: text.replace(b"--color=auto", b"--color=always")}
            if ok
            else None
        )
        steps = (Step("again", {}, None),) if name == "repeat" else ()
        yield Case(name, before, after, steps=steps)


def promote():
    """Argument ROOT. In ticket.json require top-level approved to be boolean
    true and state to equal the string ready. Change state to active, remove
    optional draft and append the string active to history (a required array).
    Preserve every other JSON value. Whitespace and object order may change.
    Reject missing, malformed or invalid inputs without changing any bytes.
    A repeat run must fail without appending again. UTF-8, no duplicate keys,
    no concurrent writers or links."""
    base = {
        "approved": True,
        "state": "ready",
        "draft": False,
        "history": ["opened"],
        "meta": {"state": "ready", "draft": 1},
    }
    for name, patch, missing, ok in [
        ("repeat", {}, None, True),
        ("optional", {"history": []}, "draft", True),
        ("unicode", {"history": ["茶", "active"]}, None, True),
        ("wrong_flag", {"approved": "true"}, None, False),
        ("numeric_flag", {"approved": 1}, None, False),
        ("unapproved", {"approved": False}, None, False),
        ("wrong_case", {"state": "Ready"}, None, False),
        ("missing_state", {}, "state", False),
        ("missing_history", {}, "history", False),
        ("null_history", {"history": None}, None, False),
        ("wrong_history", {"history": {}}, None, False),
    ]:
        ticket = {**base, **patch}
        if missing:
            del ticket[missing]
        before = {"ticket.json": json.dumps(ticket, indent=2).encode(), "keep": b"safe"}
        if not ok:
            yield Case(name, before)
            continue
        ticket.pop("draft", None)
        ticket["state"] = "active"
        ticket["history"] = [*ticket["history"], "active"]
        yield Case(
            name,
            before,
            {**before, "ticket.json": json.dumps(ticket).encode()},
            json_output="ticket.json",
            steps=(Step("again", {}, None),),
        )
    yield Case("broken", {"ticket.json": b"{"})
