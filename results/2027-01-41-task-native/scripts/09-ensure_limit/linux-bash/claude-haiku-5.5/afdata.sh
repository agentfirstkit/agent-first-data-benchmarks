#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Ensures limits.workers in ROOT/engine.json is the JSON integer 12.
# Validates everything before writing; all other bytes are preserved.

set -u

if [ "$#" -lt 1 ]; then
  printf '%s\n' 'usage: solution.sh ROOT' >&2
  exit 2
fi

root=$1

if [ ! -d "$root" ] || [ -L "$root" ]; then
  printf '%s\n' 'error: ROOT is not a directory' >&2
  exit 1
fi

file=$root/engine.json

if [ ! -f "$file" ] || [ -L "$file" ]; then
  printf '%s\n' 'error: engine.json is missing or not a regular file' >&2
  exit 1
fi

# Parse check and container type check (fails on malformed JSON).
afdata read "$file" /limits --raw --require-type object >/dev/null 2>&1 || {
  printf '%s\n' 'error: cannot parse engine.json or /limits is not an object' >&2
  exit 1
}

# Read the current value; must exist and be an integer (no fraction/exponent).
cur=$(afdata read "$file" /limits/workers --raw --require-type integer --to text 2>/dev/null) || {
  printf '%s\n' 'error: limits.workers is missing or not an integer' >&2
  exit 1
}

if [ "$cur" = 12 ]; then
  exit 0
fi

afdata set "$file" /limits/workers --json 12 \
  --require-existing --require-source-type integer \
  --expect /limits/workers --equals-json "$cur" \
  --output plain >/dev/null 2>&1 || {
  printf '%s\n' 'error: failed to update engine.json' >&2
  exit 1
}

# Verify the result.
new=$(afdata read "$file" /limits/workers --raw --require-type integer --to text 2>/dev/null) || exit 1
if [ "$new" != 12 ]; then
  printf '%s\n' 'error: verification failed' >&2
  exit 1
fi

exit 0
