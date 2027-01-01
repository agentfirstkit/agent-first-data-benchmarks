#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Writes ROOT/inventory.json: a JSON array of the regular files under ROOT/data
# (recursive, hidden entries included) whose names end in the literal suffix
# .txt, as paths relative to data/ with / separators, sorted ordinally.
set -u

if [ "$#" -ne 1 ]; then
  printf '%s\n' "usage: solution.sh ROOT" >&2
  exit 2
fi

root=$1

if [ -z "$root" ]; then
  printf '%s\n' "error: ROOT is empty" >&2
  exit 2
fi

if [ ! -d "$root" ]; then
  printf '%s\n' "error: ROOT is not a directory" >&2
  exit 1
fi

# Absolute physical path, so no `..` segments reach afdata.
root=$(cd -- "$root" && pwd -P) || exit 1

data="$root/data"

if [ -L "$data" ]; then
  printf '%s\n' "error: data/ is a symbolic link" >&2
  exit 1
fi

if [ ! -e "$data" ]; then
  printf '%s\n' "error: data/ is missing" >&2
  exit 1
fi

if [ ! -d "$data" ]; then
  printf '%s\n' "error: data/ is not a directory" >&2
  exit 1
fi

out="$root/inventory.json"

if [ -L "$out" ] || { [ -e "$out" ] && [ ! -f "$out" ]; }; then
  printf '%s\n' "error: inventory.json exists and is not a regular file" >&2
  exit 1
fi

# afdata lists regular files only, sorted, publishes the JSON array atomically.
afdata file list "$data" --recursive --suffix .txt --relative \
  --output-file "$out" --replace >/dev/null
rc=$?
if [ "$rc" -ne 0 ]; then
  printf '%s\n' "error: failed to write inventory.json" >&2
  exit 1
fi

chmod 644 -- "$out" || exit 1

exit 0
