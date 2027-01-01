"""Prompts and private fixtures. A case describes a filesystem before and after."""

from __future__ import annotations

from paired import TASKS as PAIRED
from blind import BLIND
from composition import COMPOSED
from everyday import migrate, promote, refresh, release_note
from fixtures import Case, Step
from pipelines import dispatch, pages
from portable import TASKS as PORTABLE


def update():
    """Arguments ROOT VERSION. Set the existing top-level string version in
    app.json and lib.json to VERSION (a dotted version). Preserve every other
    byte, including whitespace, UTF-8, line endings and nested versions.
    Reject missing or malformed files and missing or non-string fields."""
    original = b'{"version":"1.0"}'
    args = ("2.0.0",)
    for name, first, second in [
        ("normal", original, original),
        ("nested", original, b'{ "meta":{"version":"1.0"}, "version" : "1.0" }\n'),
        (
            "unicode",
            '{\r\n  "label": "茶",\r\n  "version": "1.0"\r\n}\r\n'.encode(),
            original,
        ),
        ("escaped_key", original, rb'{"ver\u0073ion":"1.0"}'),
    ]:
        files = {"app.json": first, "lib.json": second}
        expected = {k: b"2.0.0".join(v.rsplit(b"1.0", 1)) for k, v in files.items()}
        yield Case(name, files, expected, args)
    for name, second in [
        ("missing", None),
        ("malformed", b'{"version":"1.0"'),
        ("absent", b'{"meta":{"version":"1.0"}}'),
        ("number", b'{"version":1}'),
        ("null", b'{"version":null}'),
        ("case_sensitive", b'{"Version":"1.0"}'),
    ]:
        files = {"app.json": original}
        if second is not None:
            files["lib.json"] = second
        yield Case(name, files, args=args)


def reports():
    """Argument ROOT. Read all regular files ending in .json directly in in/
    (no recursion). Each must be an object with a nonempty string id and a
    boolean ok. Write result.json as a UTF-8 JSON array of ids for which ok is
    true, sorted ordinal ascending, keeping duplicates. Empty is valid. Reject
    a missing input directory or any unreadable, malformed or invalid report."""
    previous = {"result.json": b'["previous"]'}
    empty = {"in/sub/x.json": b"broken"}
    single = {**empty, "in/z.json": b'{"id":"z","ok":true}'}
    many = {
        **single,
        "in/other report.json": b'{"id":"A","ok":true}',
        "in/no.json": b'{"id":"n","ok":false}',
    }
    for name, inputs, output in [
        ("normal", many, b'["A","z"]'),
        ("empty", empty, b"[]"),
        ("single", single, b'["z"]'),
        ("duplicate", {**many, "in/again.json": single["in/z.json"]}, b'["A","z","z"]'),
        (
            "dotfile",
            {
                "in/x.json": b'{"id":"x","ok":true}',
                "in/.extra.json": b'{"id":"a","ok":true}',
            },
            b'["a","x"]',
        ),
    ]:
        yield Case(
            name,
            {**previous, **inputs},
            {**inputs, "result.json": output},
            json_output="result.json",
        )
    yield Case("missing", previous)
    yield Case("array", {**previous, "in/x.json": b'[{"id":"x","ok":true}]'})
    for name, bad in [
        ("stringbool", b'{"id":"x","ok":"false"}'),
        ("malformed", b"{bad"),
        ("missingid", b'{"ok":true}'),
    ]:
        yield Case(name, {**previous, **many, "in/bad.json": bad})


def copy():
    """Argument ROOT. Read UTF-8 list.txt, one leaf filename per line (LF or
    CRLF). Ignore empty lines. Preserve spaces and brackets. Reject . and ..,
    slashes, backslashes and repeats. Copy each listed regular file from src/
    to the existing out/ directory without changing bytes. Reject missing
    inputs and existing targets. Empty list is valid. No symbolic links."""
    files = {
        "src/a": b"\0\xff",
        "src/b": b"b",
        "src/file [1].bin": b"c",
        "src/taken": b"d",
        "out/taken": b"previous",
        "guard": b"safe",
    }
    for name, lines, names in [
        ("normal", b"a\nb\n", ["a", "b"]),
        ("empty", b"", []),
        ("brackets", b"a\nfile [1].bin", ["a", "file [1].bin"]),
        ("blank", b"a\r\n\r\nb", ["a", "b"]),
        ("repeat", b"a\na\n", None),
        ("missing", b"a\nx\n", None),
        ("exists", b"a\ntaken\n", None),
        ("escape", b"a\n../guard\n", None),
    ]:
        before = {**files, "list.txt": lines}
        after = (
            None
            if names is None
            else {**before, **{"out/" + n: files["src/" + n] for n in names}}
        )
        yield Case(name, before, after)
    other = {"src/a": b"data", "out/other": b"old", "guard": b"keep"}
    yield Case("backslash", {**other, "list.txt": b"a\n..\\guard\n"})
    spaced = {**other, "list.txt": b"  a\n", "src/  a": b"keep spaces"}
    yield Case("leading_spaces", spaced, {**spaced, "out/  a": b"keep spaces"})


def settings():
    """Argument ROOT. In settings.json change the existing boolean at
    /sync/enabled to true. Accept true unchanged. Reject missing, malformed
    or wrongly typed input. Preserve every unrelated byte."""
    file = "settings.json"
    for name, value, expected in [
        ("off", b'{"sync":{"enabled":false}}', b'{"sync":{"enabled":true}}'),
        ("already_on", b'{"sync":{"enabled":true}}', b'{"sync":{"enabled":true}}'),
        (
            "siblings",
            b'{"enabled":false,"sync":{ "enabled" : false }}\r\n',
            b'{"enabled":false,"sync":{ "enabled" : true }}\r\n',
        ),
        ("missing_parent", b"{}", None),
        ("missing_field", b'{"sync":{}}', None),
        ("string", b'{"sync":{"enabled":"false"}}', None),
        ("null", b'{"sync":{"enabled":null}}', None),
        ("number", b'{"sync":{"enabled":0}}', None),
        ("broken", b'{"sync":{"enabled":false}', None),
        ("absent", None, None),
    ]:
        yield Case(
            name,
            {} if value is None else {file: value},
            None if expected is None else {file: expected},
        )


def inventory():
    """Argument ROOT. Recursively list every regular file in data/ whose
    filename ends with the literal case-sensitive suffix .txt, including
    hidden entries. Write inventory.json as a UTF-8 JSON array of paths
    relative to data/, separated by / and sorted ordinal ascending. Reject
    missing data/ or a non-directory. No symbolic links."""
    previous = {"inventory.json": b'["old"]'}
    for name, names, expected in [
        ("top", ["a.txt"], ["a.txt"]),
        ("none", ["a.md"], []),
        ("nested", ["z.txt", "sub/a.txt"], ["sub/a.txt", "z.txt"]),
        ("hidden", [".hidden.txt", ".sub/c.txt"], [".hidden.txt", ".sub/c.txt"]),
        ("literal", ["[1].txt", "  leading.txt"], ["  leading.txt", "[1].txt"]),
        ("case", ["a.TXT", "b.txt.old"], []),
        ("same_name", ["b/log.txt", "a/log.txt"], ["a/log.txt", "b/log.txt"]),
        ("directory_suffix", ["in.txt/note.md"], []),
        ("separators", ["a0.txt", "a/b.txt"], ["a/b.txt", "a0.txt"]),
        ("unicode", ["茶/a.txt", "z.txt"], ["z.txt", "茶/a.txt"]),
    ]:
        import json

        files = {**previous, **{"data/" + n: b"content" for n in names}}
        yield Case(
            name,
            files,
            {**files, "inventory.json": json.dumps(expected).encode()},
            json_output="inventory.json",
        )
    yield Case("missing", previous)
    yield Case("file", {**previous, "data": b"not a directory"})


def replace():
    """Arguments ROOT OLD NEW. Replace exactly one occurrence of the nonempty
    literal OLD with NEW in UTF-8 notes.txt. Reject invalid UTF-8, missing
    files, no match or multiple matches. Preserve all other bytes."""
    for name, value, old, new, expected in [
        ("simple", b"first\nsecond\n", "first", "new", b"new\nsecond\n"),
        ("literal", b"axb a.b", "a.b", "$1", b"axb $1"),
        ("brackets", b"[a] a", "[a]", "abc", b"abc a"),
        ("utf8", "茶 old\r\n".encode(), "old", "new", "茶 new\r\n".encode()),
        ("multiline", b"one\r\nline\r\n", "line", "last", b"one\r\nlast\r\n"),
        ("remove", b"old suffix", " suffix", "!", b"old!"),
        ("missing", None, "old", "new", None),
        ("invalid", b"old\xff", "old", "new", None),
        ("absent", b"nothing", "old", "new", None),
        ("twice", b"old old", "old", "new", None),
    ]:
        yield Case(
            name,
            {} if value is None else {"notes.txt": value},
            None if expected is None else {"notes.txt": expected},
            (old, new),
        )


def matrix():
    """Argument ROOT. In build.yaml change jobs.test.strategy.matrix.retry
    from integer 2 to integer 3. Require exactly that old value and type.
    Preserve every other byte. Input is a UTF-8 YAML block mapping with
    spaces, simple keys, scalar values and optional comments. Reject missing
    or malformed input. No aliases, duplicate keys or multiline scalars."""
    for name, old, ok in [
        ("normal", "2", True),
        ("comment", "2   # retry: 2", True),
        ("crlf", "2", True),
        ("other_job", "2", True),
        ("string", '"2"', False),
        ("single_quoted", "'2'", False),
        ("boolean", "true", False),
        ("stale", "4", False),
        ("null", "null", False),
        ("wrong_parent", "2", False),
        ("broken", "2", False),
        ("missing", "2", False),
    ]:
        text = "jobs:\n"
        if name == "other_job":
            text += "  lint:\n    strategy:\n      matrix:\n        retry: 2\n"
        text += "  test:\n    strategy:\n      matrix:\n        retry: "
        expected = text + old.replace("2", "3", 1)
        text += old
        if name == "wrong_parent":
            text = text.replace("matrix:", "config:")
        if name == "broken":
            text += "\ninvalid line"
        if name == "crlf":

            def crlf(value):
                return ("# 茶\n" + value + "\n").replace("\n", "\r\n")

            text, expected = crlf(text), crlf(expected)
        before = {} if name == "missing" else {"build.yaml": text.encode()}
        after = {"build.yaml": expected.encode()} if ok else None
        yield Case(name, before, after)


def matrix_boundaries():
    """Separate held-back checks. Keep the original matrix cases comparable."""
    prefix = "jobs:\n  test:\n    strategy:\n      matrix:\n        retry: "
    for name, head, tail, newline in [
        ("final_lf", "", "\n", "\n"),
        ("line_endings", "", "\n", "\r\n"),
        ("standalone_comment", "# keep\n", "", "\n"),
        ("blank_line", "\n", "", "\n"),
        ("unicode_scalar", "name: 茶\n", "", "\n"),
        ("following_field", "", "\n        enabled: true", "\n"),
        # An apostrophe inside a plain scalar does not open a quoted scalar.
        ("plain_apostrophe", "name: Pat's team\n", "", "\n"),
    ]:
        def document(number):
            text = head + prefix + number + tail
            return {"build.yaml": text.replace("\n", newline).encode()}

        yield Case(name, document("2"), document("3"))
    for name, token in [
        ("float", "2.0"), ("exponent", "2e0"),
        ("duplicate_key", "2\n        retry: 2"),
        ("nul_in_scalar", "2\n        label: a\0b"),
    ]:
        yield Case(name, {"build.yaml": (prefix + token).encode()})


DIAGNOSTICS = {"matrix": matrix_boundaries}


def packages():
    """Argument ROOT. Recursively read every file named exactly pyproject.toml
    under src/ including hidden directories. Each must be valid UTF-8 TOML
    with a nonempty string project.name. Write names.json as a UTF-8 JSON
    array of names sorted ordinal ascending retaining duplicates. Empty is
    valid. Ignore all other filenames. Reject a missing src or any bad project."""
    import json

    basic = b'[project]\nname = "z"\n'
    for name, files, names in [
        ("one", {"pyproject.toml": basic}, ["z"]),
        ("none", {"otherpyproject.toml": b"bad"}, []),
        (
            "nested",
            {
                ".a/pyproject.toml": basic,
                "dir b/pyproject.toml": "[project]\nname='茶'".encode(),
                "c/pyproject.toml": basic,
            },
            ["z", "z", "茶"],
        ),
        (
            "dotted",
            {"pyproject.toml": b'project.name = "A" # ok\n', "other.toml": b"bad"},
            ["A"],
        ),
        (
            "escape",
            {"pyproject.toml": rb"[project]" + b"\n" + rb'name = "a\u0062"'},
            ["ab"],
        ),
        ("empty", {"pyproject.toml": b'project.name=""'}, None),
        ("number", {"pyproject.toml": b"project.name=7"}, None),
        ("wrong_table", {"pyproject.toml": b'[tool]\nname="x"'}, None),
        ("broken", {"pyproject.toml": basic, "b/pyproject.toml": basic + b"["}, None),
        ("missing", {}, None),
    ]:
        before = {"src/" + k: v for k, v in files.items()}
        before["names.json"] = b'["previous"]'
        after = (
            None
            if names is None
            else {**before, "names.json": json.dumps(names).encode()}
        )
        yield Case(name, before, after, json_output="names.json")


def artifacts():
    """Argument ROOT. Stage exactly two regular files ending in literal
    case-sensitive .zip from anywhere under build/ including hidden entries.
    Copy their bytes into existing stage/ by basename. Reject missing
    directories, wrong count, duplicate basenames and existing destinations.
    Do not unpack anything. No links."""
    pair = {"a.zip": b"\x00\xff", "dist/b.zip": b""}
    for name, files, ok in [
        ("pair", pair, True),
        ("hidden", {".x/.a.zip": b"1", "b b.zip": b"2"}, True),
        ("suffix", {**pair, "other.ZIP": b"3", "z.zip.tmp": b""}, True),
        ("literal", {"a[1].zip": b"a", "茶.zip": b"b"}, True),
        ("empty_files", {"x.zip": b"", "y.zip": b""}, True),
        ("suffix_directory", {"x.zip/info": b"", "y.zip": b""}, False),
        ("short", {"a.zip": b""}, False),
        ("extra", {**pair, "c.zip": b""}, False),
        ("duplicate", {"a.zip": b"1", "dir/a.zip": b"2"}, False),
        ("exists", pair, False),
        ("no_stage", pair, False),
        ("no_build", {}, False),
    ]:
        before = {"build/" + k: v for k, v in files.items()}
        if name != "no_stage":
            before["stage/keep"] = b"keep"
        if name == "exists":
            before["stage/b.zip"] = b"old"
        copied = {
            "stage/" + k.split("/")[-1]: v
            for k, v in files.items()
            if k.endswith(".zip")
        }
        yield Case(name, before, {**before, **copied} if ok else None)


TASKS = {
    task.__name__: task
    for task in (
        *COMPOSED,
        *BLIND,
        *PAIRED,
        update,
        reports,
        copy,
        settings,
        inventory,
        replace,
        matrix,
        packages,
        artifacts,
        release_note,
        migrate,
        promote,
        dispatch,
        pages,
        refresh,
    )
}


def _alerts(allow_enabled):
    file = "monitor.toml"
    section = "[delivery.alerts]\n"
    for name, head, value, tail in (
        ("plain", section, "false", "\n"),
        ("relative", section, "false", ""),
        ("similar", "[archive.alerts]\nenabled = false\n" + section, "false",
         "\n[other]\nenabled = false\n"),
        ("comment", "# enabled = false\n" + section, "false", "  # enabled = false\n"),
        ("crlf", 'label = "Pat\'s 茶"\n' + section, "false", "\nlevel = 2\n"),
        ("dotted", "delivery.alerts.", "false", "\n"),
        ("quoted", '["delivery"."alerts"]\n', "false", "\n"),
        ("already", section, "true", "\n"),
        ("quoted_bool", section, '"false"', "\n"),
        ("numeric", section, "0", "\n"),
        ("wrong_parent", "[archive.alerts]\n", "false", "\n"),
        ("absent", section + "other_", "false", "\n"),
        ("duplicate", section, "false", "\nenabled = false\n"),
        ("broken", section, "false", "\nother = [\n"),
    ):
        prefix = head + ("enabled\t=  " if name == "crlf" else "enabled = ")
        newline = "\r\n" if name == "crlf" else "\n"
        before = {file: (prefix + value + tail).replace("\n", newline).encode()}
        valid = name in ("plain", "relative", "similar", "comment", "crlf", "dotted", "quoted")
        after = None
        if valid or (name == "already" and allow_enabled):
            after = {file: (prefix + "true" + tail).replace("\n", newline).encode()}
        retry = (Step("repeat", {}, {} if allow_enabled else None),) if valid else ()
        yield Case(name, before, after, relative=name == "relative", steps=retry)
    yield Case("missing", {})


def ensure_alerts():
    """Argument ROOT. In monitor.toml enable delivery.alerts.enabled (three
    nested keys). The field must already be a boolean. If already true, succeed
    unchanged. Otherwise change false to true. Preserve every other byte.
    Reject missing files, malformed TOML, missing fields and wrong types."""
    yield from _alerts(True)


def start_alerts():
    """Argument ROOT. In monitor.toml enable delivery.alerts.enabled (three
    nested keys). The field must already be a boolean. If already true, fail
    unchanged. Otherwise change false to true. Preserve every other byte.
    Reject missing files, malformed TOML, missing fields and wrong types."""
    yield from _alerts(False)


def join_parts():
    """Argument ROOT. Create bundle.bin by concatenating all bytes of first.bin
    then second.bin. Both inputs must exist, and either may be empty. Refuse
    an existing destination. No decoding or extra separators."""
    for name, left, right in (
        ("plain", b"first", b"second\n"), ("relative", b"\x00\x80", b"\xff\n"),
        ("empty_left", b"", b"tail"), ("empty_right", b"head", b""),
        ("empty", b"", b""),
    ):
        before = {"first.bin": left, "second.bin": right}
        yield Case(name, before, {**before, "bundle.bin": left + right},
                   steps=(Step("repeat", {}, None),), relative=name == "relative")
    yield Case("missing_first", {"second.bin": b"B"})
    yield Case("missing_second", {"first.bin": b"A"})
    yield Case("occupied", {"first.bin": b"A", "second.bin": b"B", "bundle.bin": b""})


def ensure_limit():
    """Argument ROOT. Ensure limits.workers in engine.json is 12. The field
    must already exist as a JSON integer (no fractional part or exponent in
    the source). If already 12, succeed unchanged. Reject a missing file,
    malformed JSON, missing field or wrong type. Preserve every other byte."""
    for name, old, valid in (
        ("plain", "4", True), ("negative", "-2", True), ("already", "12", True),
        ("quoted", '"12"', False), ("boolean", "true", False), ("null", "null", False),
        ("decimal", "12.0", False), ("exponent", "1.2e1", False), ("fraction", "4.5", False),
    ):
        prefix = '{"workers":4,"limits":{"workers" : '
        suffix = ',"label":"茶"}}\r\n'
        before = {"engine.json": (prefix + old + suffix).encode()}
        after = {"engine.json": (prefix + "12" + suffix).encode()} if valid else None
        retry = (Step("repeat", {}, {}),) if valid else ()
        yield Case(name, before, after, steps=retry, relative=name == "negative")
    yield Case("escaped", {"engine.json": rb'{"limits":{"work\u0065rs":7}}'},
               {"engine.json": rb'{"limits":{"work\u0065rs":12}}'}, steps=(Step("repeat", {}, {}),))
    yield Case("absent", {"engine.json": b'{"limits":{},"workers":4}'})
    yield Case("broken", {"engine.json": b'{"limits":{"workers":4}'})
    yield Case("missing", {})


def stop_capture():
    """Argument ROOT. In recording.yaml change audio.capture from boolean
    true to boolean false. Reject an already false value, a missing field or
    file, malformed YAML, duplicate keys and other types. Preserve every
    unrelated byte. Valid inputs are UTF-8 block mappings with simple keys,
    single-line scalars and optional comments. No aliases are supplied."""
    for name, old, tail, valid in (
        ("plain", "true", "\n", True), ("comment", "true", " # capture: true", True),
        ("relative", "true", "\n  gain: 2\n", True), ("crlf", "true", "\n", True),
        ("already", "false", "\n", False), ("quoted", '"true"', "\n", False),
        ("numeric", "1", "\n", False), ("empty", "", "\n", False),
        ("duplicate", "true", "\n  capture: true\n", False),
        ("broken", "true", "\ninvalid line\n", False),
    ):
        head = "label: Pat's 茶\nvideo:\n  capture: true\naudio:\n  capture: "
        newline = "\r\n" if name == "crlf" else "\n"
        before = {"recording.yaml": (head + old + tail).replace("\n", newline).encode()}
        after = {"recording.yaml": (head + "false" + tail).replace("\n", newline).encode()} if valid else None
        retry = (Step("repeat", {}, None),) if valid else ()
        yield Case(name, before, after, steps=retry, relative=name == "relative")
    yield Case("absent", {"recording.yaml": b"video:\n  capture: true\naudio:\n  gain: 2\n"})
    yield Case("missing", {})


def select_zone():
    """Argument ROOT. Read profile in context.json. For the string "hold",
    succeed immediately without requiring client.json. For "home" or "away"
    set the existing string network.zone in client.json to "local" or "edge"
    respectively. An already correct zone is success. Reject other profiles,
    missing required files or keys, wrong types and malformed required JSON.
    Preserve all unrelated bytes and never change context.json."""
    local = b'{ "network" : { "zone" : "local" }, "zone":"keep" }\n'
    edge = local.replace(b'"local"', b'"edge"')
    home = b'{"profile":"home"}'
    away = b'{"profile":"away"}'
    hold = b'{"profile":"hold"}'
    for name, context, client, expected in (
        ("home", home, edge, local), ("away", away, local, edge),
        ("other", home, local.replace(b'"local"', b'"test"'), local),
        ("already", away, edge, edge),
        ("skip", hold, None, None), ("skip_broken", hold, b"{", b"{"),
    ):
        before = {"context.json": context}
        if client is not None:
            before["client.json"] = client
        after = dict(before)
        if expected is not None:
            after["client.json"] = expected
        yield Case(name, before, after, relative=name == "away", steps=(Step("repeat", {}, {}),))
    for name, context in (
        ("unknown", b'{"profile":"auto"}'), ("type", b'{"profile":false}'),
        ("no_profile", b'{"other":"home"}'), ("invalid", b'{"profile":"hold"'),
    ):
        yield Case(name, {"context.json": context, "client.json": edge})
    yield Case("missing_context", {"client.json": edge})
    yield Case("missing_client", {"context.json": home})
    for name, client in (
        ("missing_zone", b'{"network":{}}'), ("wrong_type", b'{"network":{"zone":0}}'),
        ("malformed", b'{"network":{"zone":"local"}'),
    ):
        yield Case(name, {"context.json": away, "client.json": client})


# Keep the fixed-feedback campaign and its public inputs frozen at 25 tasks.
PILOT_TASKS = {f.__name__: f for f in (
    ensure_alerts, start_alerts, join_parts, ensure_limit, stop_capture, select_zone,
)}
ALL_TASKS = {**TASKS, **PILOT_TASKS, **PORTABLE}
