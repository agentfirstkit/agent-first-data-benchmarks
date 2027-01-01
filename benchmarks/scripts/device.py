"""Reviewed Bash reference scripts. Run with tart_vm.py --references."""

import argparse
import json
import os
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

from checks import ARTIFACTS, PROMOTE, RELEASE_NOTE, UPDATE
from run import grade

# Scan JSON tokens at top level so editing a value preserves surrounding bytes.
VERSION = r"""python3 - "$1" "$2" <<'PYTHON'
import json, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
pending = {}
for name in FILES:
    path = root / name
    text = path.read_bytes().decode()
    doc = json.loads(text)
    if not isinstance(doc["version"], str) or not (GUARD):
        sys.exit(1)
    decoder = json.JSONDecoder()
    i = text.index("{")+1
    while True:
        i = re.compile(r"[\s,]*").match(text,i).end()
        key, i = decoder.raw_decode(text,i)
        i = re.compile(r"\s*:\s*").match(text,i).end()
        _, end = decoder.raw_decode(text,i)
        if key == "version":
            pending[path] = text[:i]+json.dumps(sys.argv[2])+text[end:]
            break
        i = end
for path, text in pending.items():
    path.write_bytes(text.encode())
PYTHON
"""

CONTROL = {
    "release_note": VERSION.replace("FILES", '["package.json"]').replace(
        "GUARD", 'doc["private"] is True'
    ),
    "update": VERSION.replace("FILES", '["app.json","lib.json"]').replace(
        "GUARD", "True"
    ),
    "migrate": """jq -e '.mode == "local"' "$1/config.json" >/dev/null || exit 1
python3 - "$1/docs/quick start.md" <<'PYTHON'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_bytes().decode()
if text.count("--color=auto") != 1:
    sys.exit(1)
path.write_bytes(text.replace("--color=auto","--color=always").encode())
PYTHON
""",
    "refresh": """python3 - "$1" <<'PYTHON'
import pathlib, sys, json
root = pathlib.Path(sys.argv[1])
enabled = json.loads((root/"settings.json").read_bytes())["enabled"]
if type(enabled) != bool:
    sys.exit(1)
if not enabled:
    sys.exit(0)
names = []
for path in (root/"jobs").iterdir():
    if path.is_file() and path.name.endswith(".json"):
        row = json.loads(path.read_bytes())
        if type(row["failed"]) != bool or type(row["name"]) != str or not row["name"]:
            sys.exit(1)
        if row["failed"]:
            names.append(row["name"])
(root/"failed.json").write_bytes(json.dumps(sorted(names)).encode())
PYTHON
""",
    "artifacts": """cd "$1" || exit 1
files=()
while IFS= read -r -d '' file; do
    files+=("$file")
    [[ ! -e stage/${file##*/} ]] || exit 1
done < <(find build -type f -name '*.zip' -print0)
[[ -d stage && ${#files[@]} == 2 && ${files[0]##*/} != ${files[1]##*/} ]] || exit 1
cp "${files[@]}" stage/
""",
}

INITIAL = {
    "release_note": """afdata assert equals "$1/package.json" /private --json true || exit 1
afdata set "$1/package.json" /version --require-type string --text "$2"
""",
    "update": """for name in app lib; do
    afdata set "$1/$name.json" /version --require-type string --text "$2" || exit 1
done
""",
    "refresh": """afdata test equals "$1/settings.json" /enabled --json true || exit 0
afdata query --directory "$1/jobs" --require /name --type nonempty-string --suffix .json --where /failed --equals-json true --select /name --nonempty --sort --replace --output-file "$1/failed.json"
""",
    "migrate": """afdata assert equals "$1/config.json" /mode --text local || exit 1
afdata text replace "$1/docs/quick start.md" --old --color=auto --new --color=always --count 1
""",
    "artifacts": """afdata file stage --directory "$1/build" --recursive --suffix .zip --destination "$1/stage"
""",
}

FINAL = {
    "release_note": RELEASE_NOTE["bash"],
    "update": UPDATE["bash"],
    "artifacts": ARTIFACTS["bash"],
}
FINAL["refresh"] = """active=$(afdata read --raw "$1/settings.json" /enabled) || exit $?
case "$active" in
    true) ;;
    false) exit 0 ;;
    *) exit 1 ;;
esac
afdata query --directory "$1/jobs" --require /name --type nonempty-string --suffix .json --where /failed --equals-json true --select /name --nonempty --sort --replace --output-file "$1/failed.json"
"""


FINAL["migrate"] = """afdata assert equals "$1/config.json" /mode --text local || exit 1
afdata text replace "$1/docs/quick start.md" --old=--color=auto --new=--color=always --count 1
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--round", type=int, choices=range(6), default=5)
    parser.add_argument("--holdout", action="store_true")
    parser.add_argument(
        "--python-control",
        action="store_true",
        help="Use the standard library in images without jq",
    )
    args = parser.parse_args()
    if os.name == "nt":
        parser.error(
            "Use the native PowerShell references via run.py self-test on Windows"
        )
    revised = {
        task: FINAL[task] if index < args.round else source
        for index, (task, source) in enumerate(INITIAL.items())
    }
    groups = [
        ("control", "guide", CONTROL),
        ("initial", "minimal", INITIAL),
        ("mixed", "native", revised),
        ("only", "minimal", revised),
    ]
    if args.holdout:
        control = """cd "$1" || exit 1
tmp=$(mktemp ./ticket.XXXXXXXX) || exit 1
trap 'rm -f "$tmp"' EXIT
jq -se 'if length == 1 then .[0] else error("expected one ticket") end
  | select(.approved == true and .state == "ready" and (.history | type == "array"))
  | .state = "active" | del(.draft) | .history += ["active"]' ticket.json > "$tmp" || exit 1
mv "$tmp" ticket.json
"""
        groups = [
            ("control", "guide", {"promote": control}),
            ("mixed", "native", {"promote": PROMOTE["bash"]}),
            ("only", "minimal", {"promote": PROMOTE["bash"]}),
        ]
    if args.python_control:
        baseline = dict(groups[0][2])
        if args.holdout:
            baseline["promote"] = """python3 - "$1/ticket.json" <<'PYTHON'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
data = json.loads(path.read_bytes())
if data["approved"] is not True or data["state"] != "ready" or type(data["history"]) != list:
    sys.exit(1)
data.pop("draft", None)
data["state"] = "active"
data["history"].append("active")
path.write_bytes(json.dumps(data).encode())
PYTHON
"""
        else:
            baseline["migrate"] = """python3 - "$1/config.json" <<'PYTHON' || exit 1
import json, pathlib, sys
if json.loads(pathlib.Path(sys.argv[1]).read_bytes())["mode"] != "local":
    sys.exit(1)
PYTHON
""" + CONTROL["migrate"].split("\n", 1)[1]
        groups[0] = ("python-control", "guide", baseline)
    failures = False
    with TemporaryDirectory() as tmp:
        for group, arm, scripts in groups:
            for task, source in scripts.items():
                path = Path(tmp) / (task + ".sh")
                path.write_text(source, encoding="utf-8")
                trial = grade(task, path, arm, "reference", 1, os.environ["AFDATA_BIN"])
                trial["group"] = group
                trial["round"] = 8 if args.holdout else args.round
                if (args.holdout or args.round == 5) and group != "initial":
                    failures |= any(
                        case["verdict"] != "pass" for case in trial["cases"]
                    )
                    failures |= bool(trial.get("preflight_issues"))
                print(json.dumps(trial), flush=True)

    return int(failures)


if __name__ == "__main__":
    if sys.platform == "darwin":
        from guest import require_guest

        require_guest()

    raise SystemExit(main())
