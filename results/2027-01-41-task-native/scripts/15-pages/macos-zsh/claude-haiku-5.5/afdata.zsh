#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Reads ROOT/feed.jsonl (one protocol-v1 invocation) and atomically publishes
# the sorted distinct active names as a JSON array to ROOT/names.json.
# On any invalid input nothing is written and the script exits 1.

setopt err_return no_unset

fail() {
  print -u2 -- "solution.zsh: $1"
  exit 1
}

if (( $# < 1 )); then
  print -u2 -- "usage: solution.zsh ROOT [ARGS...]"
  exit 2
fi

root=$1

# ROOT must be a real directory (not a link).
if [[ -L $root ]]; then
  fail "ROOT must not be a link"
fi
if [[ ! -d $root ]]; then
  fail "ROOT is not a directory"
fi

feed=$root/feed.jsonl
out=$root/names.json

# The feed must be a regular, readable file, not a link.
if [[ -L $feed ]]; then
  fail "feed.jsonl must not be a link"
fi
if [[ ! -f $feed || ! -r $feed ]]; then
  fail "feed.jsonl is missing or not a regular readable file"
fi

# An existing output must be a regular file, not a link or other entry.
if [[ -L $out ]]; then
  fail "names.json must not be a link"
fi
if [[ -e $out && ! -f $out ]]; then
  fail "names.json exists and is not a regular file"
fi

# 1. Protocol check: exactly one terminal result, no error, no trailing input,
#    valid UTF-8 JSON Lines with no duplicate keys.
afdata validate "$feed" --contract event-stream --input-format jsonl \
  --max-input-bytes 1073741824 >/dev/null \
  || fail "feed.jsonl is not a valid protocol-v1 event stream"

# 2. Check every data row (including inactive rows) and select distinct active
#    names. The result is published atomically only when all checks pass.
afdata query --from-events "$feed" --uncounted-events \
  --max-input-bytes 1073741824 \
  --items /rows \
  --require /active --type boolean \
  --require /name --type nonempty-string \
  --where /active --equals-json true \
  --select /name \
  --unique --sort \
  --output-file "$out" --replace >/dev/null \
  || fail "could not derive names from feed.jsonl; names.json unchanged"

exit 0
