#!/bin/bash
# Usage: solution.sh ROOT OLD NEW
# Replace OLD with NEW in ROOT/notice.txt only when there are exactly two
# non-overlapping literal matches. Otherwise exit nonzero and change nothing.

if [ "$#" -ne 3 ]; then
    printf '%s\n' "usage: solution.sh ROOT OLD NEW" >&2
    exit 2
fi

root=$1
old=$2
new=$3

if [ -z "$old" ]; then
    printf '%s\n' "error: OLD must be nonempty" >&2
    exit 2
fi

case $root in
    -*) root="./$root" ;;
esac

if [ -L "$root" ] || [ ! -d "$root" ]; then
    printf '%s\n' "error: ROOT is not a directory" >&2
    exit 1
fi

file=$root/notice.txt

if [ -L "$file" ] || [ ! -f "$file" ]; then
    printf '%s\n' "error: notice.txt is missing or not a regular file" >&2
    exit 1
fi

# Count literal matches first (afdata text find, exact count 2).
# Replacement below is also guarded by --count 2 and leaves the file intact on mismatch.
if ! afdata text find "$file" --text="$old" --count 2 >/dev/null; then
    printf '%s\n' "error: OLD does not occur exactly twice" >&2
    exit 1
fi

if ! afdata text replace "$file" --old="$old" --new="$new" --count 2 >/dev/null; then
    printf '%s\n' "error: replacement failed; file unchanged" >&2
    exit 1
fi

exit 0
