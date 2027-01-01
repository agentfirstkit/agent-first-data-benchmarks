#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Copies each regular file named in ROOT/list.txt from ROOT/src/ to ROOT/out/.
# Validates everything before changing anything; rolls back on mid-copy failure.

LC_ALL=C
export LC_ALL

fail() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

[ "$#" -eq 1 ] || fail "usage: $0 ROOT"

root=$1
[ -n "$root" ] || fail "ROOT is empty"
case $root in
  -*) root=./$root ;;
esac
[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT must be a real directory"

src=$root/src
out=$root/out
list=$root/list.txt

[ -d "$src" ] && [ ! -L "$src" ] || fail "src/ must be a real directory"
[ -d "$out" ] && [ ! -L "$out" ] || fail "out/ must be a real directory"
[ -f "$list" ] && [ ! -L "$list" ] || fail "list.txt must be a regular file"

# NUL bytes cannot be represented in bash variables; reject them.
tr -d '\000' < "$list" | cmp -s - "$list" || fail "list.txt contains NUL bytes"

# Read the list through afdata: it validates UTF-8 and exits nonzero otherwise.
content=$(afdata text lines "$list" --raw)
rc=$?
[ "$rc" -eq 0 ] || fail "list.txt is not valid UTF-8 or cannot be read"

names=()
declare -A seen=()
while IFS= read -r line || [ -n "$line" ]; do
  line=${line%$'\r'}
  [ -n "$line" ] || continue
  case $line in
    .|..) fail "reserved name in list: $line" ;;
    */*|*\\*) fail "name contains a path separator: $line" ;;
  esac
  if [ -n "${seen[$line]+x}" ]; then
    fail "duplicate name in list: $line"
  fi
  seen[$line]=1
  names+=("$line")
done <<< "$content"

# Validate every input and target before copying anything.
for name in "${names[@]}"; do
  s=$src/$name
  d=$out/$name
  [ -f "$s" ] && [ ! -L "$s" ] || fail "missing or non-regular source: $name"
  if [ -e "$d" ] || [ -L "$d" ]; then
    fail "target already exists: $name"
  fi
done

copied=()
for name in "${names[@]}"; do
  s=$src/$name
  d=$out/$name
  if ! afdata file copy "$s" "$d" --under "$root" --verify-content >/dev/null; then
    for done_name in "${copied[@]}"; do
      rm -f -- "$out/$done_name"
    done
    fail "copy failed: $name"
  fi
  copied+=("$name")
done

exit 0
