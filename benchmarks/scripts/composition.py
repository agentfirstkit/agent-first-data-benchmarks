"""Multi-decision workloads with independent expected trees."""

import json

import boundaries

from fixtures import Case, Step


def doc(**fields):
    return json.dumps(fields, ensure_ascii=False).encode()


def routing():
    """Argument ROOT ($1). Refresh routes.json. Read boolean enabled from
    policy.json. False succeeds without reading anything else or changing
    bytes. Otherwise check primary.json then backup.json in order, stopping
    at the first healthy=true. Only a valid boolean false permits fallback.
    Missing or malformed checked health, or neither healthy, fails.
    Scan only direct .json files of the selected directory (primary or backup).
    Each must have boolean live and nonempty string name, even inactive files.
    Write the sorted unique live names as a JSON array (empty allowed).
    Re-evaluate on every run. Ignore unused sources. UTF-8, case sensitive.
    File layout: ROOT/policy.json contains enabled. ROOT/primary.json and
    ROOT/backup.json contain healthy. They are siblings of the directories
    ROOT/primary/ and ROOT/backup/ respectively. Scan the corresponding
    directory, including hidden .json files. Create or replace ROOT/routes.json.
    All fields are top-level. A required file or field missing is an error."""
    old = {"routes.json": b'["old"]'}
    down = doc(healthy=False)
    up = doc(healthy=True)
    base = {
        **old,
        "policy.json": doc(enabled=True),
        "primary.json": up,
        "backup.json": up,
        "primary/a.json": doc(live=True, name="z"),
        "primary/b b.json": doc(live=True, name="A"),
        "primary/c.json": doc(live=True, name="z"),
        "primary/d.json": doc(live=False, name="off"),
        "primary/x/sub.json": b"{",
        "backup/a.json": doc(live=True, name="east"),
        "backup/n.txt": b"{",
    }
    path = "routes.json"
    normal = {path: b'["A","z"]'}
    other = {path: b'["east"]'}
    yield Case("switch", base, {**base, **normal}, json_output=path, steps=(
        Step("retry", {}, normal),
        Step("failover", {"primary.json": down}, other),
        Step("bad_refresh", {"backup/a.json": b"{"}, None),
    ))
    for name, patch, output in [
        ("disabled", {"policy.json": doc(enabled=False), "primary.json": b"{"}, old),
        ("ignore_backup", {"backup.json": b"{"}, normal),
        ("empty", {"primary.json": down, "backup/a.json": doc(live=False, name="a")}, {path: b"[]"}),
        ("both_down", {"primary.json": down, "backup.json": down}, None),
        ("bad_flag", {"policy.json": doc(enabled=1)}, None),
        ("bad_health", {"primary.json": doc(healthy="false")}, None),
        ("bad_backup", {"primary.json": down, "backup.json": b"{"}, None),
        ("inactive", {"primary/d.json": doc(live=False, name="")}, None),
        ("bad_live", {"primary/d.json": doc(live=0, name="x")}, None),
    ]:
        files = {**base, **patch}
        yield Case(name, files, {**files, **output} if output else None,
                   json_output=path if output != old else None)

    # Additional inputs are invisible to prompt generation.
    for name, patch, names in [
        ("no_report", {}, ["A", "z"]),
        ("hidden", {"primary/.one.json": doc(live=True, name="Alpha")}, ["A", "Alpha", "z"]),
        ("escaped", {"primary/a.json": doc(live=True, name='a"b\\c')}, ["A", 'a"b\\c', "z"]),
        ("case", {"primary/d.json": doc(live=True, name="a")}, ["A", "a", "z"]),
        ("spaces", {"primary/a.json": doc(live=True, name="  x ")}, ["  x ", "A", "z"]),
        ("alternate", {"primary.json": down, "primary/a.json": b"{",
                       "backup/b.json": doc(live=True, name="east")}, ["east"]),
        ("missing_name", {"primary/d.json": doc(live=False)}, None),
        ("missing_health", {"primary.json": doc(status=True)}, None),
    ]:
        files = {**base, **patch}
        if name == "no_report":
            del files[path]
        after = None if names is None else {**files, path: json.dumps(names).encode()}
        yield Case("extra_" + name, files, after, json_output=path)

    yield from boundaries.routes()


def quorum():
    """Argument ROOT ($1). Reconcile state.json after a deployment vote.
    Read a boolean frozen from state. If true, succeed without reading votes
    or writing. Otherwise validate all three files a.json b.json c.json.
    Each must have boolean approve and boolean veto. Any veto fails even
    with a majority. With fewer than two approvals succeed unchanged.
    With a majority require an existing string channel in state and set it
    to "stable". Preserve every other byte including spacing and nested keys.
    Re-evaluate on retries. All fields mentioned are top level."""
    state = b'{ "channel" : "beta", "meta":{"channel":"beta"}, "frozen":false }\r\n'
    yes = doc(approve=True, veto=False)
    no = doc(approve=False, veto=False)
    veto = doc(approve=False, veto=True)
    base = {"state.json": state, "a.json": yes, "b.json": no, "c.json": yes}
    result = {"state.json": state.replace(b'"beta"', b'"stable"', 1)}
    yield Case("retry", base, {**base, **result}, steps=(
        Step("repeat", {}, result),
        Step("late_veto", {"b.json": veto}, None),
    ))
    for name, patch, changes in [
        ("frozen", {"state.json": doc(frozen=True), "a.json": b"{"}, {}),
        ("minority", {"a.json": no, "state.json": doc(frozen=False)}, {}),
        ("last_two", {"a.json": no, "b.json": yes}, result),
        ("all", {"b.json": yes}, result),
        ("veto", {"b.json": veto}, None),
        ("late_invalid", {"b.json": yes, "c.json": doc(approve=True)}, None),
        ("bad_vote", {"a.json": doc(approve=1, veto=False)}, None),
        ("bad_state", {"state.json": doc(frozen=False, channel=42)}, None),
        ("bad_lock", {"state.json": doc(frozen="false")}, None),
    ]:
        files = {**base, **patch}
        yield Case(name, files, {**files, **changes} if changes is not None else None)

    for name, raw in [
        ("nested_first", b'{"meta":{"channel":"beta"},"channel":"beta","frozen":false}'),
        ("crlf", b'{\r\n "frozen":false, "channel" : "beta"\r\n}'),
        ("empty", b'{"frozen":false,"channel":""}'),
        ("escaped", br'{"channel":"a\"b","frozen":false}'),
        ("array", b'{"tags":[{"channel":"beta"}],"frozen":false,"channel":"beta"}'),
        ("literal", b'{"channel":"beta","frozen":false,"note":"beta"}'),
    ]:
        files = {**base, "state.json": raw, "b.json": yes, "c.json": no}
        value = raw.rindex(b'"channel"')
        start = raw.index(b'"', raw.index(b":", value))
        end = json.JSONDecoder().raw_decode(raw.decode(), start)[1]
        expected = raw[:start] + b'"stable"' + raw[end:]
        yield Case("extra_" + name, files, {**files, "state.json": expected})
    yield Case("extra_missing_channel", {**base, "state.json": doc(frozen=False)})
    yield Case("extra_last_veto", {**base, "b.json": yes, "c.json": veto})

    yield from boundaries.votes()


def rollout():
    """Argument ROOT ($1). Upgrade two services app.json and worker.json.
    Require boolean authorized in release.json. False succeeds untouched
    without inspecting services. Otherwise validate BOTH before writing.
    Each service needs a top-level string mode equal to "legacy" or "modern".
    Already modern needs no other check. For each legacy service require
    boolean ready true. If both qualify, change only legacy modes to "modern".
    Preserve all unrelated bytes including whitespace and nested modes.
    Invalid input must leave both files unchanged. Support mixed versions
    and retries. No concurrent writers or injected I/O failures."""
    old = b'{ "mode" : "legacy", "ready":true, "nested":{"mode":"legacy"} }\n'
    new = old.replace(b'"legacy"', b'"modern"', 1)
    done = doc(mode="modern")
    base = {"release.json": doc(authorized=True), "app.json": old, "worker.json": old}
    result = {"app.json": new, "worker.json": new}
    yield Case("retry", base, {**base, **result}, steps=(
        Step("repeat", {}, {}),
        Step("drift", {"app.json": old, "worker.json": b"{"}, None),
        Step("recover", {"worker.json": done}, {"app.json": new}),
    ))
    for name, patch, changes in [
        ("paused", {"release.json": doc(authorized=False), "app.json": b"{"}, {}),
        ("partial", {"app.json": done}, {"worker.json": new}),
        ("done", {"worker.json": done, "app.json": done}, {}),
        ("other_first", {"worker.json": done}, {"app.json": new}),
        ("bad_auth", {"release.json": doc(authorized="false")}, None),
        ("bad_second", {"worker.json": b"{"}, None),
        ("not_ready", {"worker.json": doc(mode="legacy", ready=False)}, None),
        ("wrong_type", {"app.json": doc(mode="legacy", ready=1)}, None),
        ("unknown", {"worker.json": doc(mode="next", ready=True)}, None),
    ]:
        files = {**base, **patch}
        yield Case(name, files, {**files, **changes} if changes is not None else None)

    for name, raw in [
        ("nested_first", b'{"other":{"mode":"legacy"},"ready":true,"mode":"legacy"}'),
        ("crlf", b'{\r\n "ready":true, "mode":"legacy"\r\n}'),
        ("compact", b'{"ready":true,"mode":"legacy"}'),
        ("array", b'{"tags":[{"mode":"legacy"}],"mode":"legacy","ready":true}'),
        ("literal", b'{"note":"legacy","mode":"legacy","ready":true}'),
        ("spaces", b'  { "ready" : true, "mode"  :  "legacy" }  '),
    ]:
        files = {**base, "worker.json": raw}
        start = raw.rindex(b'"legacy"')
        expected = raw[:start] + b'"modern"' + raw[start + len(b'"legacy"'):]
        yield Case("extra_" + name, files, {**files, "worker.json": expected, "app.json": new})
    yield Case("extra_missing_ready", {**base, "worker.json": doc(mode="legacy")})
    yield Case("extra_mode_type", {**base, "worker.json": doc(mode=True, ready=True)})

    yield from boundaries.services()


COMPOSED = (routing, quorum, rollout)
