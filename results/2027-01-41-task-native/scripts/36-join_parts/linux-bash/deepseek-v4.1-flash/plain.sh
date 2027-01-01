#!/bin/bash
set -u

if [ "$#" -ne 1 ]; then
    printf '%s\n' 'usage: solution.sh ROOT' >&2
    exit 1
fi

root=$1
first="${root}/first.bin"
second="${root}/second.bin"
dest="${root}/bundle.bin"

# Validate everything before creating or modifying any file.
if [ ! -d "$root" ] || [ -L "$root" ]; then
    exit 1
fi
if [ ! -f "$first" ] || [ -L "$first" ] || [ ! -r "$first" ]; then
    exit 1
fi
if [ ! -f "$second" ] || [ -L "$second" ] || [ ! -r "$second" ]; then
    exit 1
fi
if [ -e "$dest" ] || [ -L "$dest" ]; then
    exit 1
fi

# noclobber refuses to replace a destination that appears unexpectedly.
set -o noclobber
if ! cat -- "$first" "$second" > "$dest"; then
    if [ -f "$dest" ] && [ ! -L "$dest" ]; then
        rm -f -- "$dest"
    fi
    exit 1
fi

exit 0
