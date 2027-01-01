#!/bin/zsh -f
# Recurring failed-job report.
# Usage: /bin/zsh -f solution.zsh ROOT
#
# Reads ROOT/settings.json. When "enabled" is false, exits 0 without touching
# anything. When true, validates every direct regular *.json file in ROOT/jobs/
# and atomically replaces ROOT/failed.json with the sorted names of failed jobs.
# Every input is validated before ROOT/failed.json is written; on any invalid
# input the previous report is left unchanged.

emulate -L zsh
setopt NO_UNSET NO_GLOB_SUBST

die() {
  print -u2 -- "error: $*"
  exit 1
}

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 1
fi

root_arg=$1
[[ -n $root_arg ]] || die "ROOT is empty"
[[ -d $root_arg ]] || die "ROOT is not a directory"

# Canonical absolute path; every later path is built from it.
root=$(cd -- "$root_arg" && pwd -P) || die "cannot resolve ROOT"
[[ -n $root ]] || die "cannot resolve ROOT"

settings="$root/settings.json"
[[ -f $settings && ! -L $settings ]] || die "settings.json is missing or not a regular file"

# Typed read: fails unless the value exists and is a JSON boolean.
enabled=$(afdata read "$settings" /enabled --require-type boolean --raw --to text) \
  || die "settings.json: enabled is missing or not a boolean"

case $enabled in
  true) ;;
  false) exit 0 ;;
  *) die "settings.json: enabled has unexpected value" ;;
esac

jobs="$root/jobs"
[[ -d $jobs && ! -L $jobs ]] || die "jobs/ is missing or not a directory"

out="$root/failed.json"
if [[ -e $out || -L $out ]]; then
  [[ -f $out && ! -L $out ]] || die "failed.json is not a regular file"
fi

# Phase 1: validate every candidate before anything is written.
# Candidates are direct entries whose names end in .json (case-sensitive).
# Hidden names are included. Links are refused; other non-regular entries
# (directories, FIFOs, sockets) are ignored.
# Each file is read on stdin with an explicit JSON format, so names such as
# ".json" that carry no extension are still parsed as JSON.
docs_json="["
count=0
for entry in "$jobs"/*(DN); do
  name=${entry:t}
  [[ $name == *.json ]] || continue
  if [[ -L $entry ]]; then
    die "jobs/ contains a link: $name"
  fi
  [[ -f $entry ]] || continue

  kind=$(afdata type - --input-format json --raw < "$entry") \
    || die "jobs/$name: not valid JSON"
  [[ $kind == object ]] || die "jobs/$name: top-level value is not an object"

  afdata read - /failed --input-format json --require-type boolean --raw --to text < "$entry" >/dev/null \
    || die "jobs/$name: failed is missing or not a boolean"
  afdata read - /name --input-format json --require-type string --raw --to text < "$entry" >/dev/null \
    || die "jobs/$name: name is missing or not a string"
  empty=$(afdata bool equals - /name --equals-text "" --input-format json --raw < "$entry") \
    || die "jobs/$name: cannot test name"
  [[ $empty == false ]] || die "jobs/$name: name is empty"

  doc=$(<"$entry")
  if (( count > 0 )); then
    docs_json+=","
  fi
  docs_json+="$doc"
  (( count++ ))
done
docs_json+="]"

# Phase 2: filter failed jobs, sort by Unicode scalar value (keeping
# duplicates), and publish atomically. The array was built only from
# validated object documents, so the query sees exactly one row per file.
print -r -- "$docs_json" | afdata query - --input-format json \
  --require /failed --type boolean \
  --require /name --type nonempty-string \
  --where /failed --equals-json true \
  --select /name --sort \
  --output-file "$out" --replace --under "$root" >/dev/null \
  || die "report publication failed; failed.json unchanged"

exit 0
