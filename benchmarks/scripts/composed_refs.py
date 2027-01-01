"""Reference implementations for the offline Bash composition suite."""

import json
import os
import tempfile
from pathlib import Path

from run import grade

FLAG = """answer=$(afdata bool equals "$1/FILE.json" /FIELD --equals-json true --raw) || exit 1
case "$answer" in
    true) ;;
    false) exit 0 ;;
    *) exit 2 ;;
esac
"""
TOOLS = {
    "routing": FLAG.replace("FILE", "policy").replace("FIELD", "enabled") + """
answer=$(afdata bool equals "$1/primary.json" /healthy --equals-json true --raw) || exit 1
case "$answer" in
    true) source=primary ;;
    false) afdata assert equals "$1/backup.json" /healthy --equals-json true || exit 1
       source=backup ;;
    *) exit 2 ;;
esac
afdata query --directory "$1/$source" --suffix .json --require /live --type boolean --where /live --equals-json true --select /name --nonempty --sort --unique --replace --output-file "$1/routes.json"
""",
    "quorum": """answer=$(afdata bool equals "$1/state.json" /frozen --equals-json true --raw) || exit 1
case "$answer" in
    true) exit 0 ;;
    false) ;;
    *) exit 2 ;;
esac
votes=0
for file in a b c; do
    afdata assert equals "$1/$file.json" /veto --equals-json true --not || exit 1
    answer=$(afdata bool equals "$1/$file.json" /approve --equals-json true --raw) || exit 1
    case "$answer" in
        true) votes=$((votes+1)) ;;
        false) ;;
        *) exit 2 ;;
    esac
done
((votes >= 2)) || exit 0
afdata set "$1/state.json" /channel --require-type string --text stable
""",
    "rollout": FLAG.replace("FILE", "release").replace("FIELD", "authorized") + """
pending=()
for file in "$1/app.json" "$1/worker.json"; do
    mode=$(afdata read --raw "$file" /mode) || exit 1
    case "$mode" in
        '"modern"') continue ;;
        '"legacy"') afdata assert equals "$file" /ready --equals-json true || exit 1 ;;
        *) exit 1 ;;
    esac
    pending+=("$file")
done
for file in ${pending[@]+"${pending[@]}"}; do
    afdata set "$file" /mode --text modern || exit 1
done
""",
}

COMMON = """python3 - "$1" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
def load(name):
    return json.loads((root / (name + ".json")).read_bytes())
def flag(data, key):
    value = data[key]
    if type(value) != bool:
        sys.exit(1)
    return value
"""
EDIT = """def edit(name, key, value):
    path = root / (name + ".json")
    text = path.read_bytes().decode()
    decoder = json.JSONDecoder()
    i = text.index("{") + 1
    while True:
        i += len(text[i:]) - len(text[i:].lstrip(" \\t\\r\\n,"))
        field, i = decoder.raw_decode(text, i)
        i = text.index(":", i) + 1
        i += len(text[i:]) - len(text[i:].lstrip())
        old, end = decoder.raw_decode(text, i)
        if field == key:
            if type(old) != str:
                sys.exit(1)
            path.write_bytes((text[:i] + json.dumps(value) + text[end:]).encode())
            return
        i = end
"""
CONTROL = {
    "routing": """if not flag(load("policy"), "enabled"):
    sys.exit(0)
source = next(s for s in ("primary", "backup") if flag(load(s), "healthy"))
names = set()
for path in (root / source).iterdir():
    if path.is_file() and path.name.endswith(".json"):
        row = json.loads(path.read_bytes())
        if not isinstance(row["name"], str) or not row["name"]:
            sys.exit(1)
        if flag(row, "live"):
            names.add(row["name"])
(root / "routes.json").write_bytes(json.dumps(sorted(names)).encode())
""",
    "quorum": EDIT + """if not flag(load("state"), "frozen"):
    votes = 0
    for name in "abc":
        vote = load(name)
        if flag(vote, "veto"):
            sys.exit(1)
        votes += flag(vote, "approve")
    if votes >= 2:
        edit("state", "channel", "stable")
""",
    "rollout": EDIT + """if flag(load("release"), "authorized"):
    pending = []
    for name in ("app", "worker"):
        service = load(name)
        if service["mode"] == "modern":
            continue
        if service["mode"] != "legacy" or not flag(service, "ready"):
            sys.exit(1)
        pending.append(name)
    for name in pending:
        edit(name, "mode", "modern")
""",
}


def main():
    from guest import require_guest

    if Path.cwd() != Path("/work/src") or os.uname().sysname != "Linux":
        require_guest()
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "ref.sh"
        for task, source in TOOLS.items():
            for arm, script in [
                ("guide", COMMON + CONTROL[task] + "PY\n"),
                ("minimal", source),
            ]:
                path.write_text(script)
                trial = grade(task, path, arm, "reference", 1, os.environ["AFDATA_BIN"])
                print(json.dumps(trial), flush=True)
                if any(c["verdict"] != "pass" for c in trial["cases"]):
                    raise SystemExit("Failed reference " + task + " " + arm)


if __name__ == "__main__":
    main()
