#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Updates ROOT/queue.json top-level "state" from ROOT/loads.json left/right/limit.
# Exit 0 on success (including closed or unchanged state); nonzero on invalid input.

fail() { exit 1; }

[ "$#" -ge 1 ] || fail
root=$1

# Make sure a relative ROOT cannot be read as an option by afdata.
case $root in
  /*) ;;
  *) root=./$root ;;
esac

# ROOT must be a real directory; the data files must be real regular files.
[ -d "$root" ] && [ ! -L "$root" ] || fail
q=$root/queue.json
l=$root/loads.json
[ -f "$q" ] && [ ! -L "$q" ] || fail
[ -f "$l" ] && [ ! -L "$l" ] || fail

# Read the current queue state (decoded string).
state=$(afdata read "$q" /state --require-type string --raw --to text) || fail

case $state in
  closed) exit 0 ;;
  open|full) ;;
  *) fail ;;
esac

# Read an integer in 0..9999 from loads.json. Rejects strings, booleans,
# decimals, signs and anything with leading zeros.
get_int() {
  local v
  v=$(afdata read "$l" "/$1" --require-type integer --raw --to text) || return 1
  [[ $v =~ ^(0|[1-9][0-9]{0,3})$ ]] || return 1
  printf '%s' "$v"
}

left=$(get_int left) || fail
right=$(get_int right) || fail
limit=$(get_int limit) || fail

if (( left + right >= limit )); then
  new=full
else
  new=open
fi

# Nothing to change.
[ "$new" = "$state" ] && exit 0

# Replace only the value of /state; the guard checks the old state on update.
afdata set "$q" /state --text "$new" --expect /state --equals-text "$state" >/dev/null || fail

# Verify the write happened.
check=$(afdata read "$q" /state --require-type string --raw --to text) || fail
[ "$check" = "$new" ] || fail

exit 0
