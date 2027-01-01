#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Reads ROOT/jobs.csv and writes ROOT/ready.json: a JSON array of {id, title}
# for rows whose state is exactly "ready", in file order.
# All parsing, validation, filtering and publication is done by afdata.
# On any invalid input, nothing is written and the script exits nonzero.

emulate -R zsh 2>/dev/null
set -u

if (( $# < 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root=$1
case $root in
  -*) root=./$root ;;
esac

if [[ -L $root || ! -d $root ]]; then
  print -u2 -- "error: ROOT is not a real directory: $1"
  exit 1
fi

in_path=$root/jobs.csv
out_path=$root/ready.json

if [[ -L $in_path || ! -f $in_path ]]; then
  print -u2 -- "error: missing or non-regular input: $in_path"
  exit 1
fi

if [[ -L $out_path ]] || [[ -e $out_path && ! -f $out_path ]]; then
  print -u2 -- "error: output path is not a regular file: $out_path"
  exit 1
fi

# Parse, validate, filter, project and publish atomically. afdata refuses
# malformed CSV, unequal row widths, bad quoting, non-UTF-8 input, and
# duplicate or empty header names, and only publishes after success.
afdata query "$in_path" \
  --input-format csv \
  --require-column id \
  --require-column state \
  --require-column title \
  --where /state --equals-text ready \
  --field id --at /id \
  --field title --at /title \
  --max-input-bytes 1073741824 \
  --under "$root" \
  --output-file "$out_path" \
  --replace \
  --to json
rc=$?
if (( rc != 0 )); then
  print -u2 -- "error: failed to build ready.json from $in_path"
  exit 1
fi
exit 0
