#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Reads ROOT/jobs.csv (UTF-8 CSV with unique nonempty headers including
# id, state and title) and replaces ROOT/ready.json with a JSON array of
# {"id","title"} objects for rows whose state equals "ready", in file order.
# Invalid input exits nonzero and leaves every file unchanged.

if [ "$#" -lt 1 ]; then
  printf '%s\n' "usage: $0 ROOT" >&2
  exit 2
fi

root=$1

if [ ! -d "$root" ] || [ -L "$root" ]; then
  printf '%s\n' "error: ROOT is not a directory: $root" >&2
  exit 1
fi

if ! cd -- "$root"; then
  printf '%s\n' "error: cannot enter ROOT: $root" >&2
  exit 1
fi

# Bare names inside ROOT: afdata refuses ".." segments in paths.
in=jobs.csv
out=ready.json

if [ ! -f "$in" ] || [ -L "$in" ]; then
  printf '%s\n' "error: missing or non-regular input: $root/$in" >&2
  exit 1
fi

if [ -e "$out" ] || [ -L "$out" ]; then
  if [ ! -f "$out" ] || [ -L "$out" ]; then
    printf '%s\n' "error: existing report is not a regular file: $root/$out" >&2
    exit 1
  fi
fi

# afdata checks UTF-8, CSV quoting, row widths, unique nonempty headers and
# the required columns before anything is published. --output-file publishes
# atomically, so on failure the old report (if any) stays untouched.
if ! afdata query "$in" \
      --input-format csv \
      --require-column id \
      --require-column state \
      --require-column title \
      --where /state --equals-text ready \
      --field id --at /id \
      --field title --at /title \
      --output-file "$out" --replace >/dev/null; then
  printf '%s\n' "error: could not build report from $root/$in" >&2
  exit 1
fi

exit 0
