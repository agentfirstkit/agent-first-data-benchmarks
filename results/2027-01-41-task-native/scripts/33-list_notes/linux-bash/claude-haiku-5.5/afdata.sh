#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Writes ROOT/index.json: a JSON array of the regular files directly in
# ROOT/notes whose names end in ".md" (hidden names included), sorted by
# UTF-8 bytes. Fails without changing anything if notes/ is not a directory.

set -u

if [ "$#" -lt 1 ]; then
    echo "usage: $0 ROOT [ARGS...]" >&2
    exit 2
fi

root=$1
if [ -z "$root" ]; then
    echo "error: ROOT is empty" >&2
    exit 2
fi
# Keep option-like paths from being read as afdata flags.
case $root in
    -*) root=./$root ;;
esac

if [ ! -d "$root" ]; then
    echo "error: ROOT is not a directory: $root" >&2
    exit 1
fi

notes=$root/notes
if [ ! -d "$notes" ]; then
    echo "error: notes/ is missing or not a directory" >&2
    exit 1
fi

index=$root/index.json

# afdata lists regular files (sorted by bytes, hidden included, no recursion),
# filters by literal suffix, and publishes atomically, replacing any old index.
# On failure nothing is published, so the old index is preserved.
afdata file list "$notes" --suffix .md --relative \
    --output-file "$index" --replace >/dev/null
rc=$?
if [ "$rc" -ne 0 ]; then
    echo "error: could not write $index" >&2
    exit 1
fi

exit 0
