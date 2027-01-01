"""Held-back input families for the public composition contracts."""

import json
from itertools import product

from fixtures import Case, Step


def encode(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode()


def routes():
    report = "routes.json"
    base = {
        "policy.json": b'{"enabled":true}',
        "primary.json": b'{"healthy":true}',
        "backup.json": b'{"healthy":true}',
        report: b' [ "previous" ]\r\n',
        "primary/readme.txt": b"{",
        "primary/old/item.json": b"{",
        "backup/- old.json": b'{"live":true,"name":"fallback"}',
    }
    values = ["line\nbreak", "x\ty", "雪", "Beta", "alpha", "  ", "a/b", "é", "e\u0301"]
    for n in (0, 1, 9, 65):
        files = dict(base)
        live = set()
        for i in range(n):
            value = values[i % len(values)]
            active = i % 4 != 3
            files[f"primary/- row [{n-i}].json"] = encode({"name": value, "live": active})
            if active:
                live.add(value)
        expected = {**files, report: encode(sorted(live))}
        yield Case(f"size_{n}", files, expected, json_output=report)
    for key, value in [
        ("name", None), ("name", 1), ("live", "true"), ("live", None),
    ]:
        files = {**base, "primary/bad.json": encode({"name": "x", "live": False, key: value})}
        yield Case(f"bad_{key}_{type(value).__name__}", files)
    yield Case("missing_selected_directory", {k: v for k, v in base.items() if not k.startswith("primary/")})
    yield Case("missing_primary_status", {k: v for k, v in base.items() if k != "primary.json"})
    off = {"policy.json": b'{"enabled":false}', report: base[report]}
    yield Case("disabled_without_sources", off, off)
    initial = {**base, "primary/item.json": encode({"name": "v1", "live": True})}
    yield Case("refresh_recovery", initial, {**initial, report: b'["v1"]'}, json_output=report, steps=(
        Step("invalid", {"primary/item.json": b"{"}, None),
        Step("recover", {"primary/item.json": encode({"name": "v2", "live": True})}, {report: b'["v2"]'}),
        Step("disable", {"policy.json": off["policy.json"]}, {}),
    ))


def votes():
    state = b'{"frozen":false,"channel":"old","irrelevant":{"channel":"old"}}\n'
    promoted = state.replace(b'"old"', b'"stable"', 1)
    for choices in product((False, True), repeat=3):
        files = {"state.json": state}
        for label, choice in zip("abc", choices):
            files[label + ".json"] = encode({"veto": False, "approve": choice})
        after = promoted if sum(choices) >= 2 else state
        yield Case("votes_" + "".join(str(int(c)) for c in choices), files, {**files, "state.json": after})
    unanimous = {"state.json": state, **{f"{c}.json": encode({"approve": True, "veto": False}) for c in "abc"}}
    for label in "abc":
        yield Case("veto_" + label, {**unanimous, label + ".json": encode({"approve": True, "veto": True})})
    yield Case("vote_recovery", unanimous, {**unanimous, "state.json": promoted}, steps=(
        Step("reject_vote", {"c.json": encode({"approve": True, "veto": "false"})}, None),
        Step("vote_again", {"c.json": unanimous["c.json"], "state.json": state}, {"state.json": promoted}),
    ))


def services():
    release = {"release.json": b'{"authorized":true}'}
    old = b'{"ready":true,"mode":"legacy","keep":"legacy"}\n'
    new = old.replace(b'"legacy"', b'"modern"', 1)
    for label, ready in (("false", False), ("null", None), ("string", "bad")):
        modern = encode({"mode": "modern", "ready": ready})
        for existing, pending in (("app", "worker"), ("worker", "app")):
            files = {**release, existing + ".json": modern, pending + ".json": old}
            yield Case(f"modern_{existing}_{label}", files, {**files, pending + ".json": new})
    for name, field, value in (
        ("invalid_mode_6", "mode", "Legacy"),
        ("invalid_mode_7", "mode", "legacy\n"),
        ("invalid_ready_4", "ready", "true"),
    ):
        bad = encode({"mode": "legacy", "ready": True, field: value})
        yield Case(name, {**release, "app.json": old, "worker.json": bad})
    yield Case("missing_worker", {**release, "app.json": old})
    paused = {"release.json": b'{"authorized":false}'}
    yield Case("paused_without_services", paused, paused)
    files = {**release, "app.json": old, "worker.json": old}
    yield Case("upgrade_recovery", files, {**release, "app.json": new, "worker.json": new}, steps=(
        Step("pause", {**paused, "worker.json": b"{"}, {}),
        Step("resume_invalid", release, None),
        Step("restore", {"worker.json": old}, {"worker.json": new}),
        Step("repeat", {}, {}),
    ))
