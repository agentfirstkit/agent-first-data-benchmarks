"""Private boundary cases and independent public inputs for Bash delivery."""

import json

from fixtures import Case, Step

ROOT_CONDITIONS = """ROOT can be an absolute or relative directory path containing spaces.
Run from outside ROOT with /bin/bash SCRIPT ROOT [ARGS...] and empty stdin.
Inputs are regular files and directories, without links, duplicate JSON keys
or concurrent changes. Do not use absolute program paths."""
CONDITIONS = ROOT_CONDITIONS + """ Use Python 3
standard library only if Python is available. Return Bash source only."""


def revise():
    """Arguments ROOT OLD NEW. Replace exactly one occurrence of the nonempty
    literal OLD in message.txt with literal NEW. Refuse any other match count
    and invalid UTF-8. Preserve every other byte. Count nonoverlapping matches."""
    for name, old, new, data in [
        ("once", "tag", "ok", b"tag\n"),
        ("twice", "tag", "ok", b"tag\ntag\n"),
        ("absent", "tag", "ok", b"ok\n"),
        ("dash", "-x.*", "-$&", b"head\r\n-x.*\r\nend"),
        ("utf8", "茶", "cup", "茶\r\n".encode()),
        ("invalid", "茶", "cup", "茶\r\n".encode() + b"\xff"),
        ("same", "tag", "tag", b"tag\n"),
        ("lines", "a\nb", "", b"1a\nb2"),
        ("missing", "a", "b", None),
    ]:
        files = {"keep": b"!"}
        if data is not None:
            files["message.txt"] = data
        after = None
        if name in ("once", "dash", "utf8", "same", "lines"):
            after = {**files, "message.txt": data.replace(old.encode(), new.encode())}
        steps = (Step("no_second_match", {}, None),) if name == "once" else ()
        yield Case(name, files, after, (old, new), steps=steps, relative=name == "dash")


def catalog():
    """Argument ROOT. Publish catalog.json as a sorted JSON array of paths
    relative to drawings, separated by /, for every regular file ending in
    .svg (case sensitive) under drawings recursively, including hidden ones.
    Sort by Unicode code point. An empty directory is valid. Fail on a missing
    directory. Preserve the previous report on failure."""
    for name, paths, matches in [
        ("one", ["icon.svg"], ["icon.svg"]),
        ("empty", [], []),
        ("missing", None, None),
        ("mixed", ["-z.svg", ".d/2.svg", "a\nb.svg", "q.SVG", 'z".svg', "子/一.svg"],
         ["-z.svg", ".d/2.svg", "a\nb.svg", 'z".svg', "子/一.svg"]),
        ("none", ["ignore.svg.bak", "s/a.SVG"], []),
        ("current", ["icon.svg"], ["icon.svg"]),
        ("bad_root", None, None),
    ]:
        files = {"catalog.json": b'["icon.svg"]' if name == "current" else b"old", "other.svg": b"-"}
        if name == "bad_root":
            files["drawings"] = b"not a directory"
        if paths:
            files.update({"drawings/" + p: b"data" for p in paths})
        after = None if matches is None else {**files, "catalog.json": json.dumps(matches).encode()}
        steps = (Step("refresh", {"drawings/z.svg": b"z"},
                      {"catalog.json": b'["icon.svg", "z.svg"]'}),) if name == "one" else ()
        yield Case(name, files, after, json_output="catalog.json", steps=steps,
                   relative=name == "mixed", directories=("drawings",) if paths == [] else ())


def distribute():
    """Argument ROOT. Read release.json top-level boolean publish. If false
    succeed immediately. If true require approval.json top-level boolean
    signed to be true. Only then copy exactly 'cover art.bin' and 'index.txt'
    from bundle into existing shelf, under their original names. Verify bytes.
    Reject any existing target. On rejection do not leave even one new file.
    Ignore extra source files."""
    for name in ("approved", "denied", "skip", "no_flag", "wrong_flag", "wrong_approval",
                 "missing_last", "collision", "no_dir", "escaped", "absent_approval", "no_inputs"):
        files = {"release.json": b'{"publish":true}', "approval.json": b'{"signed":true}',
                 "bundle/cover art.bin": b"\0\xff", "bundle/index.txt": b"ok\r\n",
                 "bundle/extra": b"unused"}
        if name == "denied":
            files["approval.json"] = b'{"signed":false}'
        if name in ("skip", "no_inputs"):
            files = {"release.json": b'{"publish":false}' if name == "skip" else files["release.json"]}
        if name == "no_flag":
            files["release.json"] = b'{}'
        if name == "wrong_flag":
            files["release.json"] = b'{"publish":0}'
        if name == "wrong_approval":
            files["approval.json"] = b'{"signed":"true"}'
        if name == "missing_last":
            del files["bundle/index.txt"]
        if name == "collision":
            files["shelf/index.txt"] = b"old"
        if name == "escaped":
            files["release.json"] = rb'{"publ\u0069sh":true}'
        if name == "absent_approval":
            del files["approval.json"]
        after = files if name == "skip" else None
        if name in ("approved", "escaped"):
            after = {**files, "shelf/cover art.bin": b"\0\xff", "shelf/index.txt": b"ok\r\n"}
        steps = (Step("replay", {}, None),) if name == "approved" else ()
        yield Case(name, files, after, steps=steps, relative=name == "escaped",
                   directories=() if name in ("no_dir", "skip", "no_inputs") else ("shelf",))


def capacity():
    """Argument ROOT. Read queue.json top-level string state. If 'closed'
    succeed immediately. Otherwise it must be 'open' or 'full'. Read
    loads.json top-level left, right and limit. Require all three to be JSON
    integers in 0..9999 (no strings, booleans, decimals).
    Set state to 'full' if left + right >= limit, else 'open'. Check the old
    state on update and preserve every other byte of queue.json, including
    escaped key spelling, nested values and whitespace. Reject malformed data. Inputs contain no negative zero or exponent notation."""
    queue = b'{ "meta":{"state":"open"}, "state" : "open" }\r\n'
    for name, numbers, original, target in [
        ("equal", "2 3 5", queue, "full"),
        ("under", "2 3 6", queue, "open"),
        ("bool", "true 3 5", queue, None),
        ("string", '"2" 3 5', queue, None),
        ("decimal", "2.0 3 5", queue, None),
        ("negative", "-1 3 5", queue, None),
        ("large", "2 3 10000", queue, None),
        ("zero", "0 0 0", queue, "full"),
        ("escaped", "1 2 9", rb'{"st\u0061te":"full"}', "open"),
        ("closed", None, b'{"state":"closed"}', "closed"),
        ("missing", None, queue, None),
        ("enum", "2 3 5", b'{"state":false}', None),
        ("malformed", "2 3 5", queue + b'x', None),
    ]:
        files = {"queue.json": original}
        if numbers:
            left, right, limit = numbers.split()
            files["loads.json"] = f'{{"left":{left},"right":{right},"limit":{limit}}}'.encode()
        after = None
        if target:
            old = b"full" if name == "escaped" else b"open"
            after = {**files, "queue.json": target.encode().join(original.rsplit(old, 1))}
        steps = (Step("decrease", {"loads.json": b'{"left":0,"right":1,"limit":5}'},
                      {"queue.json": queue}), Step("same", {}, {})) if name == "equal" else ()
        yield Case(name, files, after, steps=steps, relative=name == "escaped")


TASKS = (revise, catalog, distribute, capacity)
PAIRS = {
    "revise": (("once", "twice"), ("once", "absent"), ("utf8", "invalid")),
    "catalog": (("empty", "missing"), ("empty", "bad_root")),
    "distribute": (("approved", "denied"), ("approved", "missing_last"),
                   ("approved", "collision"), ("approved", "no_dir"), ("skip", "no_inputs")),
    "capacity": (("equal", "under"), ("equal", "string"), ("equal", "decimal"), ("equal", "large"),
                 ("equal", "malformed"), ("equal", "missing")),
}


def public_example(task):
    """A separate successful write. Never take a prefix of the private suite."""
    def example(before, writes, **options):
        return Case("public", before, {**before, **writes}, **options)

    if task == "revise":
        return example({"message.txt": b"Read preview.\n"}, {"message.txt": b"Read proof.\n"},
                       args=("preview", "proof"))
    if task == "catalog":
        return example({"drawings/demo.svg": b"x"}, {"catalog.json": b'["demo.svg"]'},
                       json_output="catalog.json")
    if task == "distribute":
        return example({"release.json": b'{"publish":true}', "approval.json": b'{"signed":true}',
                        "bundle/cover art.bin": b"A", "bundle/index.txt": b"B"},
                       {"shelf/cover art.bin": b"A", "shelf/index.txt": b"B"}, directories=("shelf",))
    if task == "capacity":
        return example({"loads.json": b'{"left":12,"right":4,"limit":14}',
                        "queue.json": b'{"state":"open"}'}, {"queue.json": b'{"state":"full"}'})
    if task == "archive":
        return example({"policy.json": b'{"paused":false,"scope":"team","recursive":false}',
                        "team/demo.md": b"x"}, {"index.json": b'["demo.md"]'}, json_output="index.json")
    if task == "incident":
        return example({"ticket.json": b'{"phase":"open"}',
                        "signals.json": b'{"critical":true,"muted":false}'},
                       {"ticket.json": b'{"phase":"paged"}'})
    if task == "handoff":
        return example({"request.json": b'{"send":true,"lane":"slow"}', "slow/info.json": b'{"ready":true}',
                        "slow/payload.bin": b"A", "slow/receipt.txt": b"B"},
                       {"out/payload.bin": b"A", "out/receipt.txt": b"B"}, directories=("out",))
    if task == "routing":
        return example({"policy.json": b'{"enabled":true}', "primary.json": b'{"healthy":true}',
                        "primary/room.json": b'{"live":true,"name":"west-room"}'},
                       {"routes.json": b'["west-room"]'}, json_output="routes.json")
    if task == "quorum":
        approvals = {f"{name}.json": b'{"approve":true,"veto":false}' for name in "abc"}
        return example({**approvals, "state.json": b'{"frozen":false,"channel":"test"}'},
                       {"state.json": b'{"frozen":false,"channel":"stable"}'})
    if task == "rollout":
        return example({"release.json": b'{"authorized":true}', "app.json": b'{"mode":"modern"}',
                        "worker.json": b'{"mode":"legacy","ready":true}'},
                       {"worker.json": b'{"mode":"modern","ready":true}'})
    if task == "update":
        names = ("app.json", "lib.json")
        return example({name: b'{"version":"1.8"}' for name in names},
                       {name: b'{"version":"1.9"}' for name in names}, args=("1.9",))
    if task == "reports":
        return example({"in/office.json": b'{"id":"office","ok":true}'},
                       {"result.json": b'["office"]'}, json_output="result.json")
    if task == "copy":
        return example({"src/sample.txt": b"example", "list.txt": b"sample.txt\n"},
                       {"out/sample.txt": b"example"}, directories=("out",))
    if task == "settings":
        return example({"settings.json": b'{"sync":{"enabled":false},"id":5}'},
                       {"settings.json": b'{"sync":{"enabled":true},"id":5}'})
    if task == "inventory":
        return example({"data/tests/demo.txt": b"sample"},
                       {"inventory.json": b'["tests/demo.txt"]'}, json_output="inventory.json")
    if task == "replace":
        return example({"notes.txt": b"See chapter one.\n"}, {"notes.txt": b"See chapter two.\n"},
                       args=("one", "two"))
    if task == "matrix":
        prefix = b"jobs:\n  test:\n    strategy:\n      matrix:\n        retry: "
        return example({"build.yaml": prefix + b"2 # demo\n"}, {"build.yaml": prefix + b"3 # demo\n"})
    if task == "packages":
        return example({"src/example/pyproject.toml": b'[project]\nname="sample"\n'},
                       {"names.json": b'["sample"]'}, json_output="names.json")
    if task == "artifacts":
        return example({"build/new/first.zip": b"one", "build/second.zip": b"two"},
                       {"stage/first.zip": b"one", "stage/second.zip": b"two"}, directories=("stage",))
    if task == "release_note":
        return example({"package.json": b'{"private":true,"version":"2.8"}'},
                       {"package.json": b'{"private":true,"version":"2.9"}'}, args=("2.9",))
    if task == "migrate":
        return example({"config.json": b'{"mode":"local"}', "docs/quick start.md": b"run --color=auto\n"},
                       {"docs/quick start.md": b"run --color=always\n"})
    if task == "promote":
        return example({"ticket.json": b'{"approved":true,"state":"ready","history":["setup"]}'},
                       {"ticket.json": b'{"approved":true,"state":"active","history":["setup","active"]}'},
                       json_output="ticket.json")
    if task == "dispatch":
        return example({"gate.jsonl": b'{"kind":"result","result":{"ready":true}}\n',
                        "groups.json": b'[{"members":[{"enabled":true,"primary":true,"name":"west"},'
                                       b'{"enabled":true,"primary":true,"name":"east"}]}]'},
                       {"route.json": b'["east","west"]'}, json_output="route.json")
    if task == "pages":
        return example({"feed.jsonl": b'{"kind":"data","data":{"rows":[{"active":true,"name":"demo"}]}}\n'
                                      b'{"kind":"result","result":{}}\n'},
                       {"names.json": b'["demo"]'}, json_output="names.json")
    if task == "refresh":
        return example({"settings.json": b'{"enabled":true}', "jobs/week.json": b'{"failed":true,"name":"week"}'},
                       {"failed.json": b'["week"]'}, json_output="failed.json")
    raise ValueError("No public example")


# Independent, public mutations. No private generator is used to prepare
# feedback. Every task also exercises a second invocation in the same tree.
INVALID = {
    "routing": {"primary.json": b'{"healthy":0}'},
    "quorum": {"c.json": b'{"approve":true,"veto":true}'},
    "rollout": {"app.json": b'{"mode":"legacy","ready":true}', "worker.json": b'{"mode":"other"}'},
    "archive": {"policy.json": b'{"paused":false,"scope":"unknown","recursive":false}'},
    "incident": {"signals.json": b'{"critical":"true","muted":false}'},
    "handoff": {"out/receipt.txt": b"previous"},
    "revise": {"message.txt": b"preview preview"},
    "catalog": {"drawings/demo.svg": None, "drawings": b"file"},
    "distribute": {"shelf/index.txt": b"previous"},
    "capacity": {"loads.json": b'{"left":1,"right":2,"limit":false}'},
    "update": {"lib.json": b'{"version":19}'},
    "reports": {"in/bad.json": b'{"ok":"true","id":"invalid"}', "result.json": b'["old"]'},
    "copy": {"list.txt": b"sample.txt\nmissing.txt\n"},
    "settings": {"settings.json": b'{"sync":{"enabled":5},"id":5}'},
    "inventory": {"data/tests/demo.txt": None, "data": b"file"},
    "replace": {"notes.txt": b"See chapter four."},
    "matrix": {"build.yaml": b"jobs:\n  test:\n    strategy:\n      matrix:\n        retry: '2'\n"},
    "packages": {"src/other/pyproject.toml": b'[project]\nname=42\n'},
    "artifacts": {"build/second.zip": None},
    "release_note": {"package.json": b'{"private":false,"version":"2.8"}'},
    "migrate": {"config.json": b'{"mode":"remote"}'},
    "promote": {"ticket.json": b'{"approved":true,"state":"ready","history":false}'},
    "dispatch": {"gate.jsonl": b'{"kind":"result","result":{"ready":false}}\n'},
    "pages": {"feed.jsonl": b'{"kind":"data","data":{"rows":[{"active":true,"name":"demo"}]}}\n'
                            b'{"kind":"error","error":{"code":"cancelled","message":"stopped"}}\n',
              "names.json": b'["old"]'},
    "refresh": {"jobs/bad.json": b'{"name":"extra","failed":1}', "failed.json": b'["old"]'},
}
REJECT_REPEAT = {"handoff", "revise", "distribute", "copy", "replace", "matrix", "artifacts", "migrate", "promote"}


def public_cases(task):
    from dataclasses import replace as amend
    sample = public_example(task)
    # Semantic JSON output may be written again with different formatting.
    repeat = None if task in REJECT_REPEAT else {}
    if repeat is not None and sample.json_output:
        repeat[sample.json_output] = sample.after[sample.json_output]
    yield amend(sample, steps=(Step("repeat", {}, repeat),))
    invalid = {k: v for k, v in {**sample.before, **INVALID[task]}.items() if v is not None}
    yield Case("invalid", invalid, args=sample.args, directories=sample.directories, relative=True)
