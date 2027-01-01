"""Public-only examples. The candidate guest gets no private generator or verifier."""

import paired
from fixtures import Case, Step


# These rules are shared by all treatment arms. Keep the earlier portable
# task definitions unchanged so their published prompt hashes remain verifiable.
INPUT_RULES = r"""For JSON and JSON Lines, compare keys after decoding. ASCII restrictions
on keys apply to decoded names. "id" and "\u0069d" name the same field.
When preserving bytes, keep the original spelling of keys."""

TASK_RULES = {
    "dispatch": """Each line of gate.jsonl is a JSON object with a kind and a matching
payload. Only log and progress may precede the one final record, for example
{"kind":"result","result":{"ready":true}}. Reject data, errors, unknown
kinds and trailing records. Validate all members before publishing.
After deduplication, fewer or more than two qualifying names is an error.""",
    "catalog": """A filename can include quotes, backslashes or newlines.
Each matching path must remain one JSON string.""",
    "reports": """Include matching dotfiles. Validate every report before publishing,
including those where ok is false. An array is not a report object.""",
    "revise": """OLD and NEW are literal arguments and may start with a dash or span
lines. NEW may be empty.""",
}


def input_rules(task):
    return "\n".join(filter(None, (INPUT_RULES, TASK_RULES.get(task))))


def examples(task):
    if task in paired.INVALID:
        return list(paired.public_cases(task))
    if task in ("ensure_alerts", "start_alerts"):
        example = {"monitor.toml": "[delivery.alerts]\nenabled = false # unchanged\n"}
        writes = {"monitor.toml": example["monitor.toml"].replace("false", "true")}
        bad = {"monitor.toml": "[delivery.alerts]\nenabled = 1\n"}
    elif task == "join_parts":
        example, writes, bad = {"first.bin": "north", "second.bin": "side"}, {"bundle.bin": "northside"}, {"second.bin": "side"}
    elif task == "ensure_limit":
        example = {"engine.json": '{"limits": {"workers": 32}}\n'}
        writes = {"engine.json": example["engine.json"].replace("32", "12")}
        bad = {"engine.json": '{"limits":{"workers":true}}'}
    elif task == "stop_capture":
        example = {"recording.yaml": "audio:\n  capture: true # demo\n"}
        writes = {"recording.yaml": example["recording.yaml"].replace("true", "false")}
        bad = {"recording.yaml": "audio:\n  capture: 1\n"}
    elif task == "select_zone":
        example = {"context.json": '{"profile":"away"}', "client.json": '{"network":{"zone":"old"}}'}
        writes = {"client.json": '{"network":{"zone":"edge"}}'}
        bad = {"context.json": '{"profile":true}'}
    elif task == "retry_budget":
        example = {"worker.json": '{"active":true,"attempts": 7}'}
        writes = {"worker.json": '{"active":true,"attempts": 6}'}
        bad = {"worker.json": '{"active":"yes"}'}
    elif task == "replace_pair":
        example, writes, bad = {"notice.txt": "on on\n"}, {"notice.txt": "off off\n"}, {"notice.txt": "on\n"}
    elif task == "list_notes":
        example, writes, bad = {"notes/blue.md": "x"}, {"index.json": '["blue.md"]'}, {"notes": "file"}
    elif task == "preview_bytes":
        example, writes, bad = {"input.bin": "demo"}, {"preview.bin": "demo"}, {"preview.bin": "keep"}
    elif task == "csv_report":
        example = {"jobs.csv": "id,state,title\n001,ready,Open\n"}
        writes = {"ready.json": '[{"id":"001","title":"Open"}]'}
        bad = {"jobs.csv": "id,state,title\n001,ready\n"}
    elif task == "tsv_edit":
        example = {"jobs.tsv": "id\tstate\nblue\tqueued\n"}
        writes = {"jobs.tsv": "id\tstate\nblue\tdone\n"}
        bad = {"jobs.tsv": "id\tstate\ngreen\tqueued\n"}
    else:
        raise ValueError(task)
    args = {"replace_pair": ("on", "off"), "tsv_edit": ("blue",)}.get(task, ())
    semantic = {"list_notes": "index.json", "csv_report": "ready.json"}.get(task)
    repeat = None if task in {"join_parts", "preview_bytes", "start_alerts", "stop_capture", "replace_pair"} else {}
    cases = [Case("public", example, {**example, **writes}, args=args, json_output=semantic,
                  steps=(Step("repeat", {}, repeat),)), Case("invalid", bad, args=args, relative=True)]
    if task == "retry_budget":
        before = r'{"act\u0069ve": true, "attempt\u0073": 9}'
        after = r'{"act\u0069ve": true, "attempt\u0073": 6}'
        cases.append(Case("escaped", {"worker.json": before}, {"worker.json": after},
                          steps=(Step("repeat", {}, {}),)))
    return cases


def public_payload(task):
    def printable(tree):
        return None if tree is None else {k: v.decode() if isinstance(v, bytes) else v for k, v in tree.items()}
    return [dict(args=c.args, directories=c.directories, before=printable(c.before), relative=c.relative,
                 json_output=c.json_output, steps=[dict(name="initial", writes=printable(c.after)),
                 *[dict(name=s.name, writes=printable(s.writes)) for s in c.steps]])
            for c in examples(task)]
