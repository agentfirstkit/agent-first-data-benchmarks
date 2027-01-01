#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT ID
# Sets the state cell of the unique row whose id equals ID to "done" in ROOT/jobs.tsv.
# Validation and the cell edit are performed by afdata, which parses the TSV
# (CSV quoting, LF/CRLF, unique non-empty headers, row widths, UTF-8), checks
# the match count before publishing, and preserves all other bytes.

if (( $# != 2 )); then
  print -u2 -- "usage: solution.zsh ROOT ID"
  exit 2
fi

root=$1
id=$2

if [[ -L $root || ! -d $root ]]; then
  print -u2 -- "error: ROOT must be a real directory: $root"
  exit 1
fi

file=$root/jobs.tsv
if [[ -L $file || ! -f $file ]]; then
  print -u2 -- "error: missing or non-regular jobs.tsv in ROOT"
  exit 1
fi

# Read the current state of the unique matching row (fails on bad input).
cur=$(afdata query "$file" --where /id --equals-text="$id" --select /state --raw)
rc=$?
if (( rc != 0 )); then
  print -u2 -- "error: invalid jobs.tsv or cannot read state"
  exit 1
fi

if [[ $cur == '["done"]' ]]; then
  exit 0
fi

# Edit exactly one matching row; afdata rejects zero or multiple matches
# and leaves the file unchanged on any failure.
afdata set "$file" /state --input-format tsv --where /id --equals-text="$id" --count 1 --text done >/dev/null
rc=$?
if (( rc != 0 )); then
  print -u2 -- "error: could not set state (missing, multiple or invalid rows)"
  exit 1
fi

exit 0
