#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Refreshes ROOT/routes.json from the selected primary/ or backup/ directory.
set -u

fail() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

# Print true or false for a boolean member; fail when missing or not boolean.
read_bool() {
  local out
  out=$(afdata read "$1" "$2" --require-type boolean --raw --to text 2>/dev/null) || return 1
  case $out in
    true|false) printf '%s' "$out" ;;
    *) return 1 ;;
  esac
}

# A regular file that is not a link.
is_regular_file() {
  [ -f "$1" ] && [ ! -L "$1" ]
}

[ "$#" -ge 1 ] || fail "usage: SCRIPT ROOT"
root=$1
case $root in
  -*) root="./$root" ;;
esac
[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT is not a directory"

# 1. Policy gate. A false value succeeds without touching anything else.
is_regular_file "$root/policy.json" || fail "policy.json missing or not a regular file"
enabled=$(read_bool "$root/policy.json" /enabled) || fail "enabled missing or not boolean"
if [ "$enabled" = false ]; then
  exit 0
fi

# 2. Health selection: primary first, backup only after a valid false.
src=
for candidate in primary backup; do
  is_regular_file "$root/$candidate.json" || fail "$candidate.json missing or not a regular file"
  healthy=$(read_bool "$root/$candidate.json" /healthy) || fail "$candidate.json healthy missing or not boolean"
  if [ "$healthy" = true ]; then
    src=$candidate
    break
  fi
done
[ -n "$src" ] || fail "neither primary nor backup is healthy"

# 3. Selected directory.
dir="$root/$src"
[ -d "$dir" ] && [ ! -L "$dir" ] || fail "$src/ is missing or not a directory"

# 4. Validate every direct .json file, including hidden and inactive ones.
shopt -s dotglob nullglob
files=("$dir"/*.json)
shopt -u dotglob nullglob

for f in ${files[@]+"${files[@]}"}; do
  [ -L "$f" ] && fail "link not allowed: $f"
  [ -f "$f" ] || continue
  live=$(read_bool "$f" /live) || fail "live missing or not boolean in $f"
  read_name=$(afdata read "$f" /name --require-type string --raw --to text 2>/dev/null) \
    || fail "name missing or not a string in $f"
  empty=$(afdata bool equals "$f" /name --equals-text= --raw 2>/dev/null) \
    || fail "name check failed in $f"
  [ "$empty" = false ] || fail "name is empty in $f"
done

# 5. Publish the sorted unique live names atomically (empty array allowed).
afdata query --directory "$dir" --suffix .json \
  --where /live --equals-json true \
  --select /name --sort --unique \
  --output-file "$root/routes.json" --replace >/dev/null 2>&1 \
  || fail "could not write $root/routes.json"

exit 0
