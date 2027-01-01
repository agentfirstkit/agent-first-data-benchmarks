#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Reads ROOT/feed.jsonl (protocol-v1 event stream) and atomically writes
# ROOT/names.json: sorted, distinct names of active rows. On any failure the
# existing names.json is left unchanged.

set -u
export LC_ALL=C

fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

[ "$#" -ge 1 ] || fail "usage: solution.sh ROOT [ARGS...]"

ROOT=$1

[ -d "$ROOT" ] || fail "ROOT is not a directory"
[ -L "$ROOT" ] && fail "ROOT is a link"

feed="$ROOT/feed.jsonl"
out="$ROOT/names.json"

[ -L "$feed" ] && fail "feed.jsonl is a link"
[ -f "$feed" ] || fail "feed.jsonl is missing or not a regular file"
[ -r "$feed" ] || fail "feed.jsonl is not readable"
[ -s "$feed" ] || fail "feed.jsonl is empty"

if [ -L "$out" ]; then
  fail "names.json is a link"
fi
if [ -e "$out" ] && [ ! -f "$out" ]; then
  fail "names.json exists and is not a regular file"
fi
out_existed=0
[ -f "$out" ] && out_existed=1

# Check the whole protocol invocation: every line a valid event, duplicate
# keys rejected after decoding, exactly one terminal event at the end, and
# no trailing data. Nothing is written by this step.
if ! afdata validate "$feed" --contract event-stream --input-format jsonl >/dev/null; then
  fail "feed.jsonl is not a valid protocol-v1 invocation"
fi

# Extract rows from every data event. Each row must be an object with a
# boolean active and a nonempty string name, inactive rows included.
# The terminal must be a result without error, which query checks while
# reading. The output is staged by afdata and published only after success.
if ! afdata query --from-events "$feed" --uncounted-events \
      --items /rows \
      --require /active --type boolean \
      --require /name --type nonempty-string \
      --where /active --equals-json true \
      --select /name --unique --sort \
      --output-file "$out" --replace >/dev/null; then
  fail "feed.jsonl rejected; names.json unchanged"
fi

if [ "$out_existed" -eq 0 ]; then
  chmod 644 "$out" || fail "could not set mode on names.json"
fi

exit 0
