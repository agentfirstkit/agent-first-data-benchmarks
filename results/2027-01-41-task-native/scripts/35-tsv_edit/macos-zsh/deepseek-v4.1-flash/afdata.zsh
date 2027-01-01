#!/bin/zsh
# Update one uniquely identified record in ROOT/jobs.tsv.

if (( $# != 2 )); then
  exit 1
fi

root=$1
id=$2

if [[ -z "$root" || -L "$root" || ! -d "$root" ]]; then
  exit 1
fi

file="$root/jobs.tsv"
if [[ -L "$file" || ! -f "$file" ]]; then
  exit 1
fi

# Parse and validate the entire table, require the id/state columns, and
# require exactly one decoded-id match before changing anything.
matched_state=$(afdata query "$file" \
  --input-format tsv \
  --require-column id \
  --require-column state \
  --where /id \
  --equals-text="$id" \
  --require-count 1 \
  --select /state \
  --raw)
query_status=$?
if (( query_status != 0 )); then
  exit "$query_status"
fi

# A uniquely matched row already in the target state succeeds without writing.
if [[ "$matched_state" == '["done"]' ]]; then
  exit 0
fi

afdata edit "$file" \
  --input-format tsv \
  --where /id \
  --equals-text="$id" \
  --set /state \
  --text done \
  --count 1 >/dev/null
edit_status=$?
if (( edit_status != 0 )); then
  exit "$edit_status"
fi

exit 0
