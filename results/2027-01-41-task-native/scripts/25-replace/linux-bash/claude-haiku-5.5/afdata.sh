#!/bin/bash
# Usage: /bin/bash solution.sh ROOT OLD NEW
# Replaces exactly one non-overlapping literal occurrence of OLD with NEW in
# ROOT/notes.txt. Validates everything before writing; on any failure the
# file is left unchanged and no temporary files are created.

fail() {
  printf '%s\n' "error: $*" >&2
  exit 1
}

[ "$#" -eq 3 ] || fail "usage: solution.sh ROOT OLD NEW"

root=$1
old=$2
new=$3

[ -n "$old" ] || fail "OLD must be nonempty"

# ROOT must be a real directory (not a link).
[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT is not a directory: $root"

file="$root/notes.txt"
[ -e "$file" ] || fail "missing file: $file"
[ -L "$file" ] && fail "notes.txt must not be a link"
[ -f "$file" ] || fail "notes.txt is not a regular file"
[ -r "$file" ] && [ -w "$file" ] || fail "notes.txt is not readable and writable"

# OLD and NEW must be valid UTF-8 (checked with iconv, exit status checked).
printf '%s' "$old" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 \
  || fail "OLD is not valid UTF-8"
printf '%s' "$new" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 \
  || fail "NEW is not valid UTF-8"

# The file itself must be valid UTF-8.
iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null 2>&1 \
  || fail "notes.txt is not valid UTF-8"

# Pass the texts through the environment so leading dashes and newlines are literal.
AFD_SCRIPT_OLD=$old
AFD_SCRIPT_NEW=$new
export AFD_SCRIPT_OLD AFD_SCRIPT_NEW

# Count exactly one match (afdata reports mismatches and invalid UTF-8).
afdata text find "$file" --text-env AFD_SCRIPT_OLD --count 1 >/dev/null 2>&1
rc=$?
[ "$rc" -eq 0 ] || fail "OLD must occur exactly once in notes.txt (no match or multiple matches)"

# Perform the single replacement; afdata stages the change and publishes it atomically.
afdata text replace "$file" --old-env AFD_SCRIPT_OLD --new-env AFD_SCRIPT_NEW \
  --count 1 >/dev/null 2>&1
rc=$?
[ "$rc" -eq 0 ] || fail "replacement failed; file unchanged"

exit 0
