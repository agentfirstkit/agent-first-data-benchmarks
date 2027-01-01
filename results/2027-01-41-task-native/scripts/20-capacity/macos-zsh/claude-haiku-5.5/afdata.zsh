#!/bin/zsh
# Usage: solution.zsh ROOT [ARGS...]
# Reads ROOT/loads.json (left, right, limit) and sets ROOT/queue.json
# top-level "state" to "full" when left + right >= limit, else "open".
# A "closed" state is left untouched. Only the state value is rewritten;
# every other byte of queue.json is preserved by afdata set.

fail() {
  print -u2 -- "solution.zsh: $1"
  exit 1
}

if (( $# < 1 )); then
  print -u2 -- "usage: solution.zsh ROOT [ARGS...]"
  exit 2
fi

root=$1
if [[ -z $root ]]; then
  fail "ROOT must not be empty"
fi
# Keep a leading dash from being read as an option by afdata.
case $root in
  -*) root="./$root" ;;
esac

[[ -d $root && ! -L $root ]] || fail "ROOT is not a real directory"

queue="$root/queue.json"
loads="$root/loads.json"

[[ -f $queue && ! -L $queue ]] || fail "queue.json is missing or not a regular file"
[[ -f $loads && ! -L $loads ]] || fail "loads.json is missing or not a regular file"

# Document must be a JSON object.
doc_type=$(afdata type "$queue" --raw) || fail "queue.json is not valid JSON"
[[ $doc_type == object ]] || fail "queue.json top level is not an object"

# State must be a string; closed short-circuits success.
is_closed=$(afdata bool equals "$queue" /state --equals-text closed --raw) \
  || fail "queue.json state is missing or not a string"
if [[ $is_closed == true ]]; then
  exit 0
fi

old_state=""
is_open=$(afdata bool equals "$queue" /state --equals-text open --raw) \
  || fail "queue.json state is missing or not a string"
is_full=$(afdata bool equals "$queue" /state --equals-text full --raw) \
  || fail "queue.json state is missing or not a string"
if [[ $is_open == true ]]; then
  old_state=open
elif [[ $is_full == true ]]; then
  old_state=full
else
  fail "queue.json state must be open, full or closed"
fi

# Integers 0..9999 only: no sign, no decimal point, no exponent, no leading zero.
read_count() {
  local key=$1 value
  value=$(afdata read "$loads" "/$key" --raw --require-type integer) \
    || fail "loads.json $key must be an integer"
  if [[ ! $value =~ '^(0|[1-9][0-9]{0,3})$' ]]; then
    fail "loads.json $key must be an integer in 0..9999"
  fi
  print -r -- "$value"
}

left=$(read_count left) || exit 1
right=$(read_count right) || exit 1
limit=$(read_count limit) || exit 1

if (( left + right >= limit )); then
  new_state=full
else
  new_state=open
fi

if [[ $new_state == "$old_state" ]]; then
  exit 0
fi

# Check the old state while writing, so a stale value is rejected.
afdata set "$queue" /state --text "$new_state" \
  --expect /state --equals-text "$old_state" --require-type string \
  || fail "failed to update queue.json state"

exit 0
