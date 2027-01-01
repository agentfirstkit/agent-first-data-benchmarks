#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Creates ROOT/preview.bin from the first 17 bytes of ROOT/input.bin.
# Refuses a missing or non-regular input and any existing destination.

set -u

if (( $# < 1 )); then
    printf 'usage: %s ROOT [ARGS...]\n' "$0" >&2
    exit 2
fi

root=$1
in_path="$root/input.bin"
dest="$root/preview.bin"
tmp=""

cleanup() {
    if [[ -n $tmp ]]; then
        rm -f -- "$tmp"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

# Validate everything before changing anything.
if [[ -L $root || ! -d $root ]]; then
    printf 'error: ROOT must be a real directory: %s\n' "$root" >&2
    exit 1
fi
if [[ -L $in_path || ! -f $in_path ]]; then
    printf 'error: input.bin missing or not a regular file\n' >&2
    exit 1
fi
if [[ ! -r $in_path ]]; then
    printf 'error: input.bin not readable\n' >&2
    exit 1
fi
if [[ -e $dest || -L $dest ]]; then
    printf 'error: preview.bin already exists\n' >&2
    exit 1
fi

# Create the destination atomically with noclobber so an existing file is
# never truncated or replaced.
created=0
set -C
if ! exec 3>"$dest"; then
    set +C
    printf 'error: cannot create preview.bin (already exists?)\n' >&2
    exit 1
fi
set +C
created=1
trap 'exec 3>&-; [[ $created -eq 1 ]] && rm -f -- "$dest"; exit 1' INT TERM HUP

if ! head -c 17 -- "$in_path" >&3; then
    exec 3>&-
    rm -f -- "$dest"
    printf 'error: failed to write preview.bin\n' >&2
    exit 1
fi
if ! exec 3>&-; then
    rm -f -- "$dest"
    printf 'error: failed to close preview.bin\n' >&2
    exit 1
fi
created=0
exit 0
