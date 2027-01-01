"""Additional portable tasks isolated from frozen historical cohorts."""

import csv
import io
import json
from dataclasses import replace

from fixtures import Case, Step
from tasks import ALL_TASKS, DIAGNOSTICS


def encode(rows, delimiter, *, quote=False, ending="\r\n"):
    text = io.StringIO(newline="")
    csv.writer(text, delimiter=delimiter, lineterminator=ending,
               quoting=csv.QUOTE_ALL if quote else csv.QUOTE_MINIMAL).writerows(rows)
    return text.getvalue().encode()


def csv_report():
    """Argument ROOT. From jobs.csv write ready.json as a JSON array of
    objects with just id and title (both strings), for rows whose state
    equals ready, in file order. Replace an old report. JSON layout is
    immaterial. Require UTF-8 CSV with unique nonempty header names including
    id, state and title in any order. Extra columns are allowed. Reject
    missing input, unequal row widths and malformed quotes, preserving
    all files. Standard double-quote escaping applies, including embedded
    commas and newlines, LF or CRLF and an optional final terminator."""
    for name, rows in [
        ("normal", [["010", "ready", "Build"], ["2", "new", "Later"]]),
        ("quoted", [["007", "ready", '東京, "west"'], ["", "ready", "a\r\nb"]]),
        ("empty", []), ("none", [["x", "READY", "one"]]),
        ("escapes", [["\\", "ready", "a\tb"], ["009", "ready", ""]]),
        ("repeated", [["a", "ready", "A"], ["a", "ready", "B"]]),
    ]:
        header = ["id", "state", "title"]
        data = encode([header, *rows], ",")
        before = {"jobs.csv": data, "ready.json": b'["old"]'}
        result = [{"id": i, "title": t} for i, s, t in rows if s == "ready"]
        after = {**before, "ready.json": json.dumps(result).encode()}
        yield Case(name, before, after, json_output="ready.json", relative=name == "none",
                   steps=(Step("repeat", {}, {"ready.json": after["ready.json"]}),))
    for name, data in [("missing", None), ("width", b"id,state,title\na,ready,b\nc,ok"),
                       ("quotes", b'id,state,title\na,ready,"b\n'), ("duplicate", b"id,state,title,id\n"),
                       ("no_title", b"id,state,task\n"), ("empty_name", b"id,state,title,\n")]:
        yield Case(name, {"ready.json": b"old", **({"jobs.csv": data} if data is not None else {})})


def tsv_edit():
    """Arguments ROOT ID. In jobs.tsv set the state field of the unique
    record whose id is exactly the string ID to done. Already done succeeds.
    Preserve every other byte, including quotes, column order and line
    endings. Keep a quoted state quoted. Require UTF-8 tab-separated data
    with unique nonempty header names including id and state in any order.
    Additional fields are allowed. CSV double-quote rules apply to tabs,
    embedded quotes and newlines. Records use LF or CRLF, the last ending is
    optional. Reject missing or multiple matches, missing or malformed input
    and wrong row widths, changing nothing."""
    for name, key, state, note in [
        ("plain", "alpha", "todo", "note"), ("already", "001", "done", "keep"),
        ("special", "a.b", "", 'left\t"right"'), ("lines", "文", "bad\nstate", "a\nb"),
        ("quoted", "beta", "old", "quote"), ("relative", "-x", "todo", "space "),
    ]:
        def record(s):
            rows = [["id", "state", "note"], ["other", "old", "keep"], [key, s, note]]
            raw = encode(rows, "\t", quote=name == "quoted")
            return raw.removesuffix(b"\r\n") if name == "relative" else raw
        expected = record("done")
        if name == "lines":
            expected = expected.replace(b"\tdone\t", b'\t"done"\t')
        yield Case(name, {"jobs.tsv": record(state)}, {"jobs.tsv": expected}, (key,),
                   steps=(Step("repeat", {}, {}),), relative=name == "relative")
    for name, data in [("missing", None), ("absent", b"id\tstate\nb\tnew\n"),
                       ("duplicate", b"id\tstate\na\tx\na\ty\n"), ("width", b"id\tstate\na\tx\nb"),
                       ("quotes", b'id\tstate\na\t"unfinished'), ("header", b"id\tid\tstate\n")]:
        yield Case(name, {"jobs.tsv": data} if data is not None else {}, args=("a",))


TASKS = {**ALL_TASKS, "csv_report": csv_report, "tsv_edit": tsv_edit}


class Number(str):
    """Keep bytes such as 1e0, 12.0 and large JSON integers distinct."""


def json_layout(data, lines=False, *, escape_keys=False):
    """Change JSON presentation without reordering arrays or coercing numbers."""
    def decode(source):
        def unique(pairs):
            if len(dict(pairs)) != len(pairs):
                raise ValueError("duplicate")
            return dict(pairs)

        def invalid(_):
            raise ValueError("nonfinite")
        return json.loads(source, parse_int=Number, parse_float=Number,
                          object_pairs_hook=unique, parse_constant=invalid)

    def key(name):
        if escape_keys and name and ord(name[0]) <= 0xffff:
            return '"\\u%04x' % ord(name[0]) + json.dumps(name[1:])[1:]
        return json.dumps(name)

    def render(v, depth=0):
        if isinstance(v, Number):
            return str(v)
        if not isinstance(v, (dict, list)):
            return json.dumps(v, ensure_ascii=True)
        if isinstance(v, dict):
            left, right = "{", "}"
            fields = [key(k) + " : " + render(v[k], depth + 1) for k in reversed(v)]
        else:
            left, right = "[", "]"
            fields = [render(x, depth + 1) for x in v]
        if lines or not fields:
            return left + " " + " , ".join(fields) + " " + right
        pad = "\n" + "  " * depth
        return left + pad + "  " + ("," + pad + "  ").join(fields) + pad + right

    def changed(text):
        original = decode(text)
        result = render(original)
        if decode(result) != original:
            raise AssertionError("layout changed a JSON value")
        return result
    try:
        text = data.decode("utf8")
        if lines:
            # Keep one value per physical line and preserve blank lines and EOF.
            return "\n".join(changed(line) if line.strip() else line
                             for line in text.split("\n")).encode()
        return (changed(text) + "\n").encode()
    except (ValueError, RecursionError):
        return data


def transform(name, body):
    if name.endswith(".json"):
        return json_layout(body)
    if name.endswith(".jsonl"):
        return json_layout(body, True)
    if name.endswith((".toml", ".yaml")):
        # Only add a comment and change record separators for block fixtures.
        return b"# retain this line\r\n" + body.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
    if name in ("jobs.csv", "jobs.tsv"):
        sep = "," if name.endswith(".csv") else "\t"
        try:
            rows = list(csv.reader(io.StringIO(body.decode(), newline=""), delimiter=sep, strict=True))
        except (csv.Error, UnicodeError):
            return body
        if rows and all(len(row) == len(rows[0]) for row in rows):
            return encode([row[1:] + row[:1] for row in rows], sep, quote=True, ending="\n")
    return body


def variants(task, *, keys_only=False, windows=False):
    """Yield groups in a stable order. Only changed source files qualify for layout pairs."""
    options = {"windows": True} if windows and task == "list_notes" else {}
    for case in TASKS[task](**options):
        if not keys_only:
            yield "original", case
            yield "root", replace(case, relative=not case.relative)
        if task in {"revise", "replace", "replace_pair", "join_parts", "preview_bytes",
                    "copy", "inventory", "catalog", "list_notes", "artifacts"}:
            continue
        def mutate(name, data):
            if task != "promote" and name == case.json_output:
                return data
            if not keys_only:
                return transform(name, data)
            if not name.endswith((".json", ".jsonl")):
                return data
            result = json_layout(data, name.endswith(".jsonl"), escape_keys=True)
            # Only count pairs where a key changed relative to the first layout.
            return data if result == transform(name, data) else result

        def change(tree):
            if tree is None:
                return None
            return {name: mutate(name, data) for name, data in tree.items()}
        before = change(case.before)
        steps = tuple(replace(step, changes=change(step.changes), writes=change(step.writes))
                      for step in case.steps)
        if before != case.before or any(a.changes != b.changes for a, b in zip(steps, case.steps)):
            yield "keys" if keys_only else "layout", replace(
                case, before=before, after=change(case.after), steps=steps)
    if not keys_only and task in DIAGNOSTICS:
        for case in DIAGNOSTICS[task]():
            yield "diagnostic", case
