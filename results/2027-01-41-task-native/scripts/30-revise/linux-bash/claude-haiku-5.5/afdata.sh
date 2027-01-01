#!/bin/bash
# Usage: /bin/bash solution.sh ROOT OLD NEW
# Replaces the single literal occurrence of OLD in ROOT/message.txt with NEW.
set -u

fail() {
    printf '%s\n' "error: $*" >&2
    exit 1
}

[ "$#" -eq 3 ] || fail "usage: solution.sh ROOT OLD NEW"

root=$1
old=$2
new=$3

[ -n "$old" ] || fail "OLD must be nonempty"

# Arguments must be valid UTF-8.
printf '%s' "$old" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || fail "OLD is not valid UTF-8"
printf '%s' "$new" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || fail "NEW is not valid UTF-8"

# ROOT must be a real directory (not a link).
[ -n "$root" ] || fail "ROOT is empty"
[ -L "$root" ] && fail "ROOT is a link"
[ -d "$root" ] || fail "ROOT is not a directory"

# Use a path that cannot be parsed as an option.
case $root in
    -*) root=./$root ;;
esac

file=$root/message.txt
[ -L "$file" ] && fail "message.txt is a link"
[ -f "$file" ] || fail "message.txt is not a regular file"
[ -r "$file" ] || fail "message.txt is not readable"
[ -w "$file" ] || fail "message.txt is not writable"

# Input must be valid UTF-8 before any change.
iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null 2>&1 || fail "message.txt is not valid UTF-8"

# Count nonoverlapping literal matches; require exactly one.
afdata text find "$file" --text="$old" --count 1 >/dev/null || fail "OLD does not occur exactly once"

# Replace the single match; afdata stages the write and leaves the file intact on failure.
afdata text replace "$file" --old="$old" --new="$new" --count 1 >/dev/null || fail "replacement failed"

exit 0
