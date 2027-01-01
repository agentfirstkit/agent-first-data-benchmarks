"""Fresh paired delivery tasks. Only function docstrings go to providers."""

import json

from fixtures import Case, Step


def obj(**kwargs):
    return json.dumps(kwargs, ensure_ascii=False).encode()


def invalid(base, path, variants):
    for name, replacement in variants.items():
        files = dict(base)
        if replacement is None:
            del files[path]
        else:
            files[path] = replacement
        yield Case(name, files)


def archive():
    """Argument ROOT ($1). Rebuild ROOT/index.json for a document archive.
    All named inputs are relative to ROOT. Read policy.json boolean paused.
    If true succeed unchanged even with missing sources. Otherwise require
    boolean recursive and string scope in policy.json. Scope "team" selects
    team files. Scope "public" selects public files only when consent.json
    boolean granted is true (false or invalid fails). Reject other scopes.
    The selected directory is ROOT/team or ROOT/public and must exist.
    Ignore unused inputs. Include every regular file with exact suffix .md,
    including hidden names. If recursive is false include only direct files.
    Write a sorted JSON array of relative paths from the selected directory,
    using / separators and Unicode code point order. Empty is valid. Create
    or replace the index. All fields top level. Reject missing or mistyped
    required fields and malformed required JSON. Preserve everything on failure."""
    policy = "policy.json"
    out = "index.json"
    team = obj(paused=False, recursive=False, scope="team")
    deep = obj(paused=False, recursive=True, scope="team")
    public = obj(paused=False, recursive=True, scope="public")
    tree = {
        "team/aa.md": b"a", "team/.b.md": b"", "team/d/c.md": b"c",
        "team/d/.sub/z.md": b"", "team/no.MD": b"", "team/file.md/x": b"",
        "public/P.md": b"", "public/sub/p.md": b"", "other": b"keep",
    }
    base = {policy: team, "consent.json": b"{", **tree}
    pub = {**base, policy: public, "consent.json": obj(granted=True)}
    shallow = b'[".b.md","aa.md"]'
    full = b'[".b.md","aa.md","d/.sub/z.md","d/c.md"]'
    pubs = b'["P.md","sub/p.md"]'
    paused = {policy: obj(paused=True), out: b'[  "keep"  ]'}
    yield Case("pause", paused, paused)
    yield Case("refresh", base, {**base, out: shallow}, json_output=out, steps=(
        Step("deeper", {policy: deep}, {out: full}),
        Step("denied", {policy: public}, None),
        Step("grant", {"consent.json": obj(granted=True)}, {out: pubs}),
        Step("again", {}, {out: pubs}),
    ))
    for name, files, expected in [
        ("replace", {**base, policy: deep, out: b"bad"}, full),
        ("public", pub, pubs),
        ("empty", {policy: team, "team/note.txt": b""}, b"[]"),
        ("single", {policy: deep, "team/-.md": b""}, b'["-.md"]'),
        ("chars", {policy: team, "team/line\nbreak.md": b"", "team/雪 a.md": b""},
         json.dumps(["line\nbreak.md", "雪 a.md"]).encode()),
        ("flat_public", {**pub, policy: obj(paused=False, scope="public", recursive=False)}, b'["P.md"]'),
        ("current", {**base, out: shallow}, shallow),
    ]:
        yield Case(name, files, {**files, out: expected}, json_output=out)
    yield Case("no_dir", {policy: team, out: b"[]"})
    yield from invalid({**base, out: b"[]"}, policy, {
        "missing": None, "parse": b"{", "flag": obj(paused="false"),
        "scope": obj(paused=False, recursive=False, scope="Team"),
        "depth": obj(paused=False, recursive=1, scope="team"),
        "no_depth": obj(paused=False, scope="team"),
    })
    yield from invalid(pub, "consent.json", {
        "deny": obj(granted=False), "absent": None, "string": obj(granted="true"), "broken": b"{",
    })


def incident():
    """Argument ROOT ($1). Reconcile one alert in ROOT/ticket.json.
    Inputs are UTF-8 JSON objects directly under ROOT. All fields top level.
    Require ticket phase string. "closed" succeeds without other reads or
    changes. Accept only "open" and "paged" otherwise. Require signals.json
    boolean critical and boolean muted. If muted is true, target "open"
    even if critical. Otherwise critical means "paged". If neither flag is
    true, require BOTH east.json and west.json with boolean down. Target
    "paged" only when both are down, else "open". Ignore unused inputs.
    Before changing paged to open, require ticket boolean acknowledged true
    or fail. Other transitions ignore acknowledged. Modify only the phase
    value token, preserving every other byte including nested phase keys,
    unrelated strings and whitespace. No change if already correct.
    Malformed required JSON, missing fields and wrong types must fail."""
    ticket = "ticket.json"
    flags = "signals.json"
    def state(phase, ack=True):
        return obj(phase=phase, acknowledged=ack)
    def pair(e, w):
        return {"east.json": obj(down=e), "west.json": obj(down=w)}
    normal = obj(critical=False, muted=False)
    urgent = obj(critical=True, muted=False)
    mute = obj(critical=True, muted=True)
    opened, paged = state("open"), state("paged")
    base = {ticket: opened, flags: normal, **pair(True, True)}
    yield Case("cycle", base, {**base, ticket: paged}, steps=(
        Step("repeat", {}, {}), Step("corrupt", {"west.json": b"{"}, None),
        Step("mute", {flags: mute}, {ticket: opened}),
        Step("urgent", {flags: urgent}, {ticket: paged}),
    ))
    for name, files in [
        ("closed", {ticket: obj(phase="closed")}),
        ("one", {**base, **pair(True, False)}),
        ("neither", {**base, **pair(False, False)}),
        ("muted", {ticket: obj(phase="open"), flags: mute}),
        ("paged", {ticket: obj(phase="paged"), flags: urgent}),
    ]:
        yield Case(name, files, files)
    for name, before, after, extra in [
        ("escalate", obj(phase="open"), obj(phase="paged"), {flags: urgent}),
        ("clear", paged, opened, {flags: mute}),
        ("restore", paged, opened, {flags: normal, **pair(False, True)}),
        ("nested", b'{ "x":{"phase":"open"},"phase" : "open","note":"open"}\r\n',
         b'{ "x":{"phase":"open"},"phase" : "paged","note":"open"}\r\n', {flags: urgent}),
    ]:
        yield Case(name, {ticket: before, **extra}, {ticket: after, **extra})
    yield from invalid(base, ticket, {"unknown": obj(phase="OPEN"), "type": obj(phase=1), "missing": None})
    yield from invalid({**base, flags: mute}, ticket, {
        "no_ack": obj(phase="paged"), "refused": state("paged", False), "text_ack": state("paged", "true"),
    })
    yield from invalid(base, flags, {"bad_flags": b"{", "masked": obj(muted=True, critical=0)})
    yield from invalid({**base, **pair(False, True)}, "west.json", {"late": None, "not_bool": obj(down="false")})


def handoff():
    """Argument ROOT ($1). Stage a pair of handoff files in an existing out/
    directory. Paths are relative to ROOT. Read request.json boolean send.
    False succeeds untouched without reading anything else. If true require
    request string lane exactly "fast" or "slow". A fast request additionally
    needs approval.json boolean approved true, otherwise fail. Slow requests
    ignore approval. Read the selected directory fast/ or slow/. Its info.json
    must have boolean ready true. All consumed JSON must be valid objects with
    the required top-level fields and exact types. Copy both payload.bin and
    receipt.txt from that directory to out/ with the same names, byte for byte.
    Both sources must be regular files. Fail if either destination already
    exists, even if identical. Never create out/. Preflight all conditions
    before writing. On any invalid input fail with the entire tree unchanged.
    Ignore unrelated files. There are no symlinks, concurrent writes or I/O faults."""
    req = "request.json"
    slow = obj(send=True, lane="slow")
    fast = obj(send=True, lane="fast")
    no = obj(send=False)
    yes = obj(approved=True)
    def inputs(lane, payload, receipt):
        return {lane + "/info.json": obj(ready=True), lane + "/payload.bin": payload,
                lane + "/receipt.txt": receipt}
    base = {req: slow, "out/.keep": b"", "approval.json": b"{",
            **inputs("slow", b"\x00\xff", b"ok\r\n"), **inputs("fast", b"F", b"R")}
    express = {**base, req: fast, "approval.json": yes}
    for name, files in [
        ("slow", base), ("fast", express),
        ("empty", {**base, **inputs("slow", b"", b"")}),
        ("large", {**express, "fast/payload.bin": bytes(range(256))*260}),
        ("extra", {**base, "out/extra": b"keep", "slow/old.bin": b"ignore"}),
        ("unused", {**base, "fast/info.json": b"{"}),
    ]:
        lane = "fast" if files[req] == fast else "slow"
        writes = {"out/"+f: files[lane+"/"+f] for f in ("payload.bin", "receipt.txt")}
        yield Case(name, files, {**files, **writes}, steps=(
            Step("duplicate", {}, None), Step("pause", {req: no}, {}),
        ) if name == "slow" else ())
    off = {req: no}
    yield Case("disabled", off, off)
    yield from invalid(base, req, {"bad": b"{", "typed": obj(send="false"), "lane": obj(send=True, lane="Fast")})
    yield from invalid(express, "approval.json", {"denied": obj(approved=False), "no_approval": None, "wrong": obj(approved=1)})
    yield from invalid(base, "slow/info.json", {"wait": obj(ready=False), "invalid": obj(ready="true")})
    for path in ("slow/payload.bin", "slow/receipt.txt", "out/.keep"):
        yield Case("missing_" + path.split("/")[-1], {k: v for k, v in base.items() if k != path})
    for target in ("payload.bin", "receipt.txt"):
        yield Case("conflict_" + target, {**base, "out/"+target: base["slow/"+target]})


BLIND = (archive, incident, handoff)
