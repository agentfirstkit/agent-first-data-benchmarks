#!/bin/bash
# Usage: /bin/bash solution.sh ROOT OLD NEW
# Replaces exactly one literal occurrence of OLD in ROOT/message.txt with NEW.
export LC_ALL=C
set -u

fail() { printf '%s\n' "$*" >&2; exit 1; }

[ "$#" -eq 3 ] || fail "usage: solution.sh ROOT OLD NEW"
root=$1
old=$2
new=$3

[ -n "$old" ] || fail "OLD must be nonempty"

# Inputs must be valid UTF-8 (checked before anything is touched).
printf '%s' "$old" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || fail "OLD is not valid UTF-8"
printf '%s' "$new" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || fail "NEW is not valid UTF-8"

[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT is not a directory"
file=$root/message.txt
[ -f "$file" ] && [ ! -L "$file" ] || fail "message.txt is not a regular file"
[ -r "$file" ] && [ -w "$file" ] || fail "message.txt is not readable and writable"

iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null 2>&1 || fail "message.txt is not valid UTF-8"

# Valid UTF-8 never contains byte 0xFF, so NUL bytes are mapped to 0xFF in
# memory (bash variables cannot hold NUL) and mapped back when writing.
content=$({ tr '\000' '\377' < "$file" || exit 1; printf x; }) || fail "cannot read message.txt"
content=${content%x}

count=0
rest=$content
while [[ $rest == *"$old"* ]]; do
  count=$((count + 1))
  rest=${rest#*"$old"}
done
[ "$count" -eq 1 ] || fail "expected exactly one match of OLD, found $count"

pre=${content%%"$old"*}
post=${content#*"$old"}
result=$pre$new$post

printf '%s' "$result" | tr '\377' '\000' > "$file"
status=("${PIPESTATUS[@]}")
[ "${status[0]}" -eq 0 ] && [ "${status[1]}" -eq 0 ] || fail "failed to write message.txt"
exit 0
