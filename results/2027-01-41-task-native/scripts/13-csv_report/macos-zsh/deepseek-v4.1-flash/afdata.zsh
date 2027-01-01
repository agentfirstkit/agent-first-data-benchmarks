#!/bin/zsh -f
set -u

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root=$1
if [[ -z $root ]]; then
  print -u2 -- "ROOT must not be empty"
  exit 2
fi

# Keep relative paths from being mistaken for options.
root_dir=$root
if [[ $root_dir != /* && $root_dir != .* ]]; then
  root_dir="./$root_dir"
fi
root_dir=${root_dir%/}
if [[ -z $root_dir ]]; then
  root_dir="/"
fi

input="$root_dir/jobs.csv"
output="$root_dir/ready.json"

if [[ ! -d $root_dir ]]; then
  print -u2 -- "ROOT is not a directory"
  exit 1
fi
if [[ ! -f $input || -L $input ]]; then
  print -u2 -- "missing or non-regular input jobs.csv"
  exit 1
fi

# Validate the complete CSV before publishing anything: UTF-8, strict quoting,
# unique nonempty headers, equal row widths, and the required columns.
afdata query "$input" \
  --require-column id \
  --require-column state \
  --require-column title \
  --raw >/dev/null
rc=$?
if (( rc != 0 )); then
  exit "$rc"
fi

# Project ready rows in file order and atomically replace the old report.
afdata query "$input" \
  --require-column id \
  --require-column state \
  --require-column title \
  --where /state --equals-text ready \
  --field id --at /id \
  --field title --at /title \
  --require /id --type string \
  --require /title --type string \
  --output-file "$output" \
  --replace >/dev/null
rc=$?
if (( rc != 0 )); then
  exit "$rc"
fi

exit 0
