#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Writes ROOT/inventory.json: JSON array of regular *.txt files under ROOT/data
# (relative to data/, byte-ordinal sorted). Extra arguments are ignored.
set -u
set -o pipefail
export LC_ALL=C

die() { printf '%s\n' "error: $*" >&2; exit 1; }

[ "$#" -ge 1 ] || die "usage: $0 ROOT [ARGS...]"
ROOT=$1

[ -n "$ROOT" ] || die "empty ROOT"
[ -d "$ROOT" ] || die "ROOT is not a directory: $ROOT"
[ ! -L "$ROOT" ] || die "ROOT is a symbolic link"
[ -e "$ROOT/data" ] || die "missing data/ in ROOT"
[ ! -L "$ROOT/data" ] || die "data/ is a symbolic link"
[ -d "$ROOT/data" ] || die "data/ is not a directory"

t=""; out=""
cleanup() {
  if [ -n "$t" ]; then rm -f -- "$t"; fi
  if [ -n "$out" ]; then rm -f -- "$out"; fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

t=$(mktemp) || die "mktemp failed"
out=$(mktemp) || die "mktemp failed"

# Escape one relative path as a JSON string (decoded bytes kept as UTF-8).
json_escape() {
  local s=$1 i ch rep
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  for ((i = 1; i < 32; i++)); do
    printf -v ch "\\$(printf '%03o' "$i")"
    printf -v rep '\\u%04x' "$i"
    s=${s//"$ch"/"$rep"}
  done
  printf '%s' "$s"
}

# Collect NUL-separated paths in ordinal order, no symlinks (-type f only).
(cd -- "$ROOT" && find data -type f -name '*.txt' -print0 | LC_ALL=C sort -z > "$t") \
  || die "listing failed"

json="["
first=1
while IFS= read -r -d '' p; do
  rel=${p#data/}
  [ -n "$rel" ] || die "unexpected empty path"
  e=$(json_escape "$rel") || die "escape failed"
  if [ "$first" -eq 1 ]; then
    json+="\"$e\""
    first=0
  else
    json+=",\"$e\""
  fi
done < "$t"
json+="]"

printf '%s\n' "$json" > "$out" || die "write failed"
printf '%s\n' "$json" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 \
  || die "file names are not valid UTF-8"

mv -f -- "$out" "$ROOT/inventory.json" || die "cannot replace inventory.json"
out=""
exit 0
