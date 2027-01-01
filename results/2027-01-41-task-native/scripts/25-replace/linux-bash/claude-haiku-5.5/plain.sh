#!/bin/bash
# Usage: /bin/bash solution.sh ROOT OLD NEW
# Replaces exactly one literal occurrence of OLD with NEW in ROOT/notes.txt.
set -u
export LC_ALL=C

tmp=""
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

[ "$#" -eq 3 ] || fail "usage: $0 ROOT OLD NEW"
root=$1
old=$2
new=$3

[ -n "$old" ] || fail "OLD must be nonempty"
[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT is not a directory: $root"

file="$root/notes.txt"
[ -f "$file" ] && [ ! -L "$file" ] || fail "notes.txt is not a regular file"
[ -r "$file" ] && [ -w "$file" ] || fail "notes.txt is not readable and writable"

# Validate UTF-8 of the file and of the arguments (nothing changed yet).
iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null 2>&1 || fail "notes.txt is not valid UTF-8"
printf '%s' "$old" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || fail "OLD is not valid UTF-8"
printf '%s' "$new" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || fail "NEW is not valid UTF-8"

# Temporary output inside ROOT; removed by the trap on every exit path.
tmp=$(mktemp "$root/.notes.XXXXXX") || fail "cannot create temporary file"

# Valid UTF-8 never contains byte 0xFF, so using it as the record separator
# makes awk read the whole file as one record, preserving every byte (even NUL).
OLD=$old NEW=$new awk '
BEGIN { RS = "\377" }
{ s = s $0 }
END {
  old = ENVIRON["OLD"]
  nw = ENVIRON["NEW"]
  n = length(old)
  if (n == 0) exit 2
  cnt = 0; p = 1; first = 0
  while (1) {
    rest = substr(s, p)
    i = index(rest, old)
    if (i == 0) break
    cnt++
    if (cnt == 1) first = p + i - 1
    p = p + i - 1 + n
    if (cnt > 1) break
  }
  if (cnt != 1) exit 1
  printf "%s%s%s", substr(s, 1, first - 1), nw, substr(s, first + n)
}' < "$file" > "$tmp" || fail "OLD must occur exactly once in notes.txt"

cat -- "$tmp" > "$file" || fail "cannot write notes.txt"
cmp -s -- "$tmp" "$file" || fail "verification of notes.txt failed"
exit 0
