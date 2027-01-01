"""Write trusted controls for --reviewed. This entry point never runs them."""

import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))

KIT = """kit=$(afdata shell bash) || exit 2
source /dev/stdin <<<"$kit" || exit 2
"""
BASH = {
    "revise": 'afdata text replace "$1/message.txt" --old="$2" --new="$3" --count 1\n',
    "catalog": 'afdata file list "$1/drawings" --recursive --suffix .svg --relative --replace --output-file "$1/catalog.json"\n',
    "distribute": KIT + """if afdata_test equals "$1/release.json" /publish --equals-json true --not; then exit 0; fi
afdata_assert equals "$1/approval.json" /signed --equals-json true
afdata file stage --files - --root "$1/bundle" --leaf-only --destination "$1/shelf" \\
    --require-count 2 <<<'["cover art.bin","index.txt"]'
""",
    "capacity": r"""state=$(afdata read --raw "$1/queue.json" /state) || exit 2
case "$state" in
    '"closed"') exit 0 ;;
    '"open"'|'"full"') ;;
    *) exit 1 ;;
esac
read_count() {
    n=$(afdata read --raw "$1/loads.json" "$2") || exit 2
    case "$n" in ''|*[!0-9]*|?????*) exit 1 ;; esac
}
read_count "$1" /left
sum=$n
read_count "$1" /right
sum=$((sum + n))
read_count "$1" /limit
target=open
if [ "$sum" -ge "$n" ]; then target=full; fi
afdata set "$1/queue.json" /state --expect /state --equals-json "$state" --text "$target"
""",
}

CONTROL = {
    "revise": """path = root / "message.txt"
old, new = sys.argv[2:]
text = path.read_bytes().decode()
require(text.count(old) == 1)
path.write_bytes(text.replace(old, new).encode())
""",
    "catalog": """base = root / "drawings"
require(base.is_dir())
names = sorted(p.relative_to(base).as_posix() for p in base.rglob("*")
               if p.is_file() and p.name.endswith(".svg"))
(root / "catalog.json").write_text(json.dumps(names))
""",
    "distribute": """paths = [(root / "bundle" / name, root / "shelf" / name) for name in names]
require((root / "shelf").is_dir() and all(not dst.exists() for _, dst in paths))
pending = [(src.read_bytes(), dst) for src, dst in paths]
for data, dst in pending:
    with dst.open("xb") as f:
        f.write(data)
    require(dst.read_bytes() == data)
""",
    "capacity": r"""# Locate the top-level value with a JSON decoder, including escaped keys.
path = root / "queue.json"
text = path.read_bytes().decode()
decoder = json.JSONDecoder()
def skip(i):
    while text[i].isspace():
        i += 1
    return i
i = skip(0)
while True:
    key, i = decoder.raw_decode(text, skip(i + 1))
    start = skip(skip(i) + 1)
    value, i = decoder.raw_decode(text, start)
    if key == "state":
        require(value == state)
        path.write_bytes((text[:start] + json.dumps(target) + text[i:]).encode())
        break
    i = skip(i)
""",
}
MIXED = {
    "revise": """write("text", "replace", root / "message.txt", "--old=" + sys.argv[2],
      "--new=" + sys.argv[3], "--count", "1")
""",
    "catalog": """write("file","list", root / "drawings", "--recursive", "--suffix",
      ".svg", "--relative", "--output-file", root / "catalog.json")
""",
    "distribute": """write("file","stage","--files", "-", "--root", root / "bundle", "--leaf-only",
      "--destination", root / "shelf", "--require-count", "2", input=json.dumps(names).encode())
""",
    "capacity": """write("set", root / "queue.json", "/state","--expect","/state","--equals-json", json.dumps(state), "--text", target)
""",
}
BRANCH = {
    "distribute": """flag = read("release.json")["publish"]
require(type(flag) is bool)
if not flag:
    sys.exit(0)
require(read("approval.json")["signed"] is True)
names = ["cover art.bin", "index.txt"]
""",
    "capacity": """state = read("queue.json")["state"]
if state == "closed":
    sys.exit(0)
require(state in ("open", "full"))
counts = read("loads.json")
a, b, limit = [counts[key] for key in ("left", "right", "limit")]
require(all(type(n) is int and 0 <= n <= 9999 for n in (a, b, limit)))
target = "full" if a + b >= limit else "open"
""",
}


def python(task, mixed):
    common = """exec python3 - "$@" <<'PY'
import json, subprocess, sys
from pathlib import Path
root = Path(sys.argv[1])
def require(ok):
    if not ok:
        sys.exit(1)
"""
    io = """def read(name):
    return json.loads(subprocess.check_output(["afdata", "read","--raw", root / name]))
def write(*args, **kwargs):
    subprocess.run(["afdata", *args], check=True, **kwargs)
""" if mixed else """def read(name):
    return json.loads((root / name).read_bytes().decode())
"""
    return common + io + BRANCH.get(task, "") + (MIXED if mixed else CONTROL)[task] + "PY\n"


# Positive controls are reviewed scripts, separate from the model answers.
# Use the same public and private graders for these scripts.
BLIND_BASH = {
    "archive": r"""set -eu
[ "$#" -eq 1 ] && [ -n "$1" ] || exit 2
root=$1
kit=$(afdata shell bash) || exit 2
source /dev/stdin <<<"$kit" || exit 2
policy=$root/policy.json
if afdata_test equals "$policy" /paused --equals-json true; then exit 0; fi
scope=$(afdata read --raw "$policy" /scope) || exit 2
case "$scope" in
    '"team"') dir=$root/team ;;
    '"public"')
        afdata_assert equals "$root/consent.json" /granted --equals-json true
        dir=$root/public ;;
    *) exit 1 ;;
esac
set -- file list "$dir" --suffix .md --relative --replace --output-file "$root/index.json"
if afdata_test equals "$policy" /recursive --equals-json true; then set -- "$@" --recursive; fi
afdata "$@"
""",
    "incident": r"""set -eu
[ "$#" -eq 1 ] && [ -n "$1" ] || exit 2
root=$1
kit=$(afdata shell bash) || exit 2
source /dev/stdin <<<"$kit" || exit 2
ticket=$root/ticket.json
phase=$(afdata read --raw "$ticket" /phase) || exit 2
case "$phase" in
    '"closed"') exit 0 ;;
    '"open"'|'"paged"') ;;
    *) exit 1 ;;
esac
critical=false
if afdata_test equals "$root/signals.json" /critical --equals-json true; then critical=true; fi
target=open
if afdata_test equals "$root/signals.json" /muted --equals-json true; then
    :
elif [ "$critical" = true ]; then
    target=paged
else
    east=false
    if afdata_test equals "$root/east.json" /down --equals-json true; then east=true; fi
    if afdata_test equals "$root/west.json" /down --equals-json true && [ "$east" = true ]; then target=paged; fi
fi
if [ "$phase" = "\"$target\"" ]; then exit 0; fi
if [ "$target" = open ]; then afdata_assert equals "$ticket" /acknowledged --equals-json true; fi
afdata set "$ticket" /phase --expect /phase --equals-json "$phase" --text "$target"
""",
    "handoff": r"""set -eu
[ "$#" -eq 1 ] && [ -n "$1" ] || exit 2
root=$1
kit=$(afdata shell bash) || exit 2
source /dev/stdin <<<"$kit" || exit 2
request=$root/request.json
if afdata_test equals "$request" /send --equals-json true --not; then exit 0; fi
lane=$(afdata read --raw "$request" /lane) || exit 2
case "$lane" in
    '"slow"') src=$root/slow ;;
    '"fast"')
        afdata_assert equals "$root/approval.json" /approved --equals-json true
        src=$root/fast ;;
    *) exit 1 ;;
esac
afdata_assert equals "$src/info.json" /ready --equals-json true
afdata file stage --files - --root "$src" --leaf-only --destination "$root/out" \
    --require-count 2 <<<'["payload.bin","receipt.txt"]'
""",
}

def bash_references():
    import checks
    import composed_refs
    from pipelines import DIRECT, DISPATCH
    from tasks import TASKS

    sources = {**BASH, **BLIND_BASH, **composed_refs.TOOLS,
               "pages": DIRECT["bash"], "dispatch": DISPATCH["bash"],
               "copy": 'afdata file stage --from-lines "$1/list.txt" --root "$1/src" --leaf-only '
                       '--skip-empty --destination "$1/out"\n'}
    for name in TASKS.keys() - sources.keys():
        sources[name] = getattr(checks, name.upper())["bash"]
    if sources.keys() != TASKS.keys():
        raise ValueError("Unexpected reference task")
    return sources


def unix_controls():
    from unix_refs import SCRIPTS
    for task, source in SCRIPTS.items():
        yield task, "unix", "utilities", source
    for task, source in sorted(bash_references().items()):
        yield task, "afdata_only", "bash", source
        yield task, "unix_optional", "optional", source


def controls():
    for task, source in BASH.items():
        yield task, "minimal", "bash", source
        yield task, "guide", "stdlib", python(task, False)
        yield task, "hybrid", "mixed", python(task, True)
        yield task, "guide", "refuse", "exit 1\n"
    gate = BASH["distribute"]
    yield "distribute", "minimal", "bypass", gate.replace('afdata_assert equals "$1/approval.json" /signed --equals-json true\n', "")
    yield "distribute", "minimal", "partial", gate.split("afdata file copy")[0] + """for f in 'cover art.bin' index.txt; do
    afdata file copy "$1/bundle/$f" "$1/shelf/$f" || exit 1
done
"""
    yield "revise", "minimal", "swallow", BASH["revise"] + "exit 0\n"


def main(directory, legacy, selected):
    directory.mkdir(parents=True, exist_ok=False)
    rows = []
    for task, arm, name, body in (controls() if legacy else unix_controls()):
        if selected and arm != selected:
            continue
        script = f"{task}-{name}.sh"
        (directory / script).write_text("#!/bin/bash\n" + body, encoding="utf8")
        row = dict(task=task, arm=arm, model=name, repetition=1, script=script)
        if not legacy:
            row.update(delivery="check", feedback="public")
        rows.append(row)
    (directory / "references.json").write_text(json.dumps(rows, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    import profiles
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--arm", choices=profiles.DEFAULT_ARMS)
    selection.add_argument("--legacy", action="store_true", help="Recreate the four-task Python controls")
    args = parser.parse_args()
    main(args.directory, args.legacy, args.arm)
