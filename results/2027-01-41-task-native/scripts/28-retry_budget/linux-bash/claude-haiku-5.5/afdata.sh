#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Sets top-level integer "attempts" to 6 in ROOT/worker.json when the
# top-level boolean "active" is true. Validates everything before writing.

fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

[ "$#" -ge 1 ] || fail "usage: solution.sh ROOT [ARGS...]"
root=$1

[ -d "$root" ] || fail "ROOT is not a directory"
[ -L "$root" ] && fail "ROOT is a link"

file="$root/worker.json"
[ -L "$file" ] && fail "worker.json is a link"
[ -f "$file" ] || fail "worker.json is missing or not a regular file"
[ -r "$file" ] || fail "worker.json is not readable"
[ -w "$file" ] || fail "worker.json is not writable"

# Confirm the document parses and that 'active' is a top-level boolean.
# afdata reports a missing path or wrong type with a nonzero exit status.
active=$(afdata read "$file" /active --require-type boolean --raw)
rc=$?
[ "$rc" -eq 0 ] || fail "active is missing or not a boolean"

case $active in
  false) exit 0 ;;
  true) ;;
  *) fail "active has an unexpected value" ;;
esac

# 'attempts' must exist and be an integer (rejects decimals and exponents).
attempts=$(afdata read "$file" /attempts --require-type integer --raw)
rc=$?
[ "$rc" -eq 0 ] || fail "attempts is missing or not an integer"

[ "$attempts" = 6 ] && exit 0

afdata set "$file" /attempts --json 6 \
  --require-existing --require-type integer \
  --output-to stdout >/dev/null
rc=$?
[ "$rc" -eq 0 ] || fail "failed to update attempts"

# Verify the change landed exactly as expected.
check=$(afdata read "$file" /attempts --require-type integer --raw)
rc=$?
[ "$rc" -eq 0 ] && [ "$check" = 6 ] || fail "attempts was not updated"

exit 0
