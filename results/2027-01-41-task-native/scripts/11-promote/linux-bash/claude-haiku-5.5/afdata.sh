#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Promotes ROOT/ticket.json from ready to active, removing draft and
# appending "active" to history. Invalid input leaves every file unchanged.
set -u

fail() {
  printf '%s\n' "error: $1" >&2
  exit 1
}

[ "$#" -eq 1 ] || fail "usage: solution.sh ROOT"

root=$1
case $root in
  -*) root=./$root ;;
esac
[ -n "$root" ] || fail "ROOT is empty"
[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT must be a directory and not a link"

file=$root/ticket.json
[ -f "$file" ] && [ ! -L "$file" ] || fail "ticket.json must be a regular file and not a link"
[ -r "$file" ] && [ -w "$file" ] || fail "ticket.json must be readable and writable"
links=$(find "$file" -maxdepth 0 -type f -links 1 -print 2>/dev/null) || fail "cannot inspect ticket.json"
[ -n "$links" ] || fail "ticket.json must not have hard links"

# UTF-8 validity of the raw bytes.
iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null 2>&1 || fail "ticket.json is not valid UTF-8"

# Parse check (also rejects duplicate keys) and top-level object type.
kind=$(afdata type "$file" "" --raw 2>/dev/null) || fail "ticket.json is malformed JSON or has duplicate keys"
[ "$kind" = object ] || fail "top-level JSON value must be an object"

# approved must be the boolean true.
ok=$(afdata bool equals "$file" /approved --equals-json true --raw 2>/dev/null) || fail "approved must be a boolean true"
[ "$ok" = true ] || fail "approved must be a boolean true"

# state must be the string "ready".
ok=$(afdata bool equals "$file" /state --equals-json '"ready"' --raw 2>/dev/null) || fail "state must be the string ready"
[ "$ok" = true ] || fail "state must be the string ready"

# history must be a required array.
kind=$(afdata type "$file" /history --raw 2>/dev/null) || fail "history must exist"
[ "$kind" = array ] || fail "history must be an array"

# draft is optional.
has=$(afdata bool has "$file" /draft --raw 2>/dev/null) || fail "cannot inspect draft"

args=(edit "$file"
  --expect /approved --equals-json true
  --expect /state --equals-json '"ready"'
  --set /state --text active)
if [ "$has" = true ]; then
  args+=(--unset /draft)
fi
args+=(--add /history --text active)

# One atomic write; on failure the file is left unchanged.
afdata "${args[@]}" >/dev/null 2>&1 || fail "update rejected; ticket.json unchanged"

exit 0
