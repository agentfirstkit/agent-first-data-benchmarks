"""Fresh tasks for paired autonomous agents. Only docstrings reach the model."""

import json
from fixtures import Case, Step


def retry_budget():
    """Argument ROOT. Read worker.json. Require a top-level boolean active.
    If false, succeed without checking attempts. If true, set the existing
    top-level integer attempts to 6. Already 6 succeeds. Reject missing files,
    missing required fields and wrong types, including decimals and exponents.
    Preserve every other byte. When present this is a valid flat JSON object
    with unique ASCII identifier keys. Values are booleans, null, numbers or
    unescaped strings of ASCII letters and digits. Whitespace and order vary."""
    def row(name, before, after=None):
        files = {"worker.json": before} if before is not None else {}
        return Case(name, files, {"worker.json": after} if after is not None else None,
                    steps=(Step("repeat", {}, {}),) if after is not None else (),
                    relative=name == "relative")

    for name, start, old, end in (
        ("ordinary", '{"active":true,"attempts":', '2', '}'),
        ("relative", '{ "attempts" : ', '-18', ', "active" : true }\n'),
        ("crlf", '{\r\n\t"active":true,\r\n\t"attempts":\t', '3', '\r\n}\r\n'),
        ("decoy", '{"inactive":false,"max_attempts":7,"attempts":', '0', ',"active":true}'),
        ("wide", '{"active":true,"attempts":', '2147483649', ',"memo":"a3"}'),
        ("already", '{"active":true,"attempts":', '6', '}'),
    ):
        yield row(name, (start + old + end).encode(), (start + '6' + end).encode())
    for name, value in (("skip_absent", b'{"active":false}'),
                        ("skip_wrong", b'{"attempts":"oops","active":false}')):
        yield row(name, value, value)
    for name, value in (("missing", None), ("no_flag", b'{"attempts":3}'),
                        ("string_flag", b'{"active":"true","attempts":4}'),
                        ("number_flag", b'{"active":0}'), ("no_count", b'{"active":true}')):
        yield row(name, value)
    for name, value in (("string", '"6"'), ("null", "null"), ("boolean", "true"),
                        ("decimal", "6.0"), ("exponent", "6e0")):
        yield row(name, ('{"active":true,"attempts":' + value + '}').encode())


def replace_pair():
    """Arguments ROOT OLD NEW. Replace OLD with NEW in notice.txt only
    when there are exactly two non-overlapping matches, counted left to right.
    Match both arguments literally, even punctuation and leading dashes.
    OLD is nonempty. Both arguments are single-line strings. NEW may be empty.
    Reject a missing file or a wrong match count. Preserve all other bytes.
    The file is UTF-8 text without NUL and may lack a final newline."""
    for name, old, new, text in (
        ("plain", "old", "new", "one old\ntwo old\n"),
        ("relative", "[x].*", r"a&b\1", "[x].* + [x].*"),
        ("options", "--old", "-z", "--old\r\n--old\r\n\r\n"),
        ("slashes", "a/b", r"\&/", "a/ba/b\n\n"),
        ("erase", "<!>", "", "a<!>b<!>c"),
        ("unicode", "茶", "水", "茶橙茶\r\nlast"),
        ("overlap", "aa", "z", "aaaaa"),
        ("quote", "it's", "$HOME", "it's \t it's\n"),
        ("none", "key", "v", "KEYS? KEY"),
        ("one", "key", "v", "key"),
        ("three", "key", "v", "keykey\nkey"),
        ("empty", "a", "b", ""),
        ("missing", "a", "b", None),
    ):
        files = {"notice.txt": text.encode()} if text is not None else {}
        ok = text is not None and text.count(old) == 2
        expected = {"notice.txt": text.replace(old, new).encode()} if ok else None
        yield Case(name, files, expected, (old, new), relative=name == "relative",
                   steps=(Step("repeat", {}, None),) if ok else ())


def list_notes(*, windows=False):
    """Argument ROOT. Write index.json as a JSON array of the names of all
    regular files directly in notes/ ending in .md, including hidden names.
    No recursion. Use exact case and sort by UTF-8 bytes. Names can include
    quotes, backslashes, tabs and line feeds but no other control characters.
    An empty result is []. Replace an old index. If notes/ is absent or not
    a directory, fail and preserve the old index. JSON layout is immaterial."""
    # Win32 disallows quotes and control characters, and treats backslash as
    # a separator. Exercise literal names with metacharacters legal there.
    unusual = ("a[1].md", "back$slash.md", "two & three.md", "it's.md") if windows else (
        'a".md', "back\\slash.md", "line\nfeed.md", "t\tab.md")
    for name, names in (
        ("empty", ()), ("single", ("a.md",)), ("relative", ("z.md", "a a.md", "-n.md")),
        ("case", ("b.md", "A.md", "s.MD", "n.md.txt")),
        ("hidden", (".md", "..data.md", ".a.md", "m.md")),
        ("escape", unusual),
        ("unicode", ("茶.md", "B.md", "β.md", "7.md")),
        ("ignored", ("doc.txt", ".env", "README")),
    ):
        files = {"notes/" + n: b"text" for n in names}
        if name != "empty":
            files["notes/sub.md/hidden.md"] = b"nested"
        if name != "single":
            files["index.json"] = b"previous\n"
        selected = sorted((n for n in names if n.endswith(".md")), key=str.encode)
        result = json.dumps(selected, ensure_ascii=False).encode()
        yield Case(name, files, {**files, "index.json": result}, json_output="index.json",
                   directories=("notes",), relative=name == "relative",
                   steps=(Step("repeat", {}, {"index.json": result}),))
    yield Case("missing", {"index.json": b"keep"})
    yield Case("file", {"notes": b"file", "index.json": b"keep"})


def preview_bytes():
    """Argument ROOT. Create preview.bin from the first 17 bytes of input.bin,
    or all its bytes if shorter. Empty input is valid. Preserve arbitrary
    binary bytes. Refuse a missing input or any existing destination."""
    for name, content in (("empty", b""), ("short", b"abc\n"), ("relative", bytes(range(64))),
                          ("boundary", b"0123456789abcdefg"), ("long", b"\xff\x00\r\n" * 50)):
        before = {"input.bin": content}
        yield Case(name, before, {**before, "preview.bin": content[:17]}, relative=name == "relative",
                   steps=(Step("repeat", {}, None),))
    yield Case("existing", {"input.bin": b"new", "preview.bin": b"keep"})
    yield Case("missing", {})


TASKS = {fn.__name__: fn for fn in (retry_budget, replace_pair, list_notes, preview_bytes)}
