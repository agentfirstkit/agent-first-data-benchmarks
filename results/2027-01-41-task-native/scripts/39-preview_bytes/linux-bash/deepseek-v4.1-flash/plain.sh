#!/bin/bash
set -u

if [ "$#" -lt 1 ]; then
    printf '%s\n' "usage: solution.sh ROOT" >&2
    exit 2
fi

root=$1

if [ ! -d "$root" ]; then
    printf '%s\n' "error: ROOT is not a directory" >&2
    exit 1
fi

input=$root/input.bin
destination=$root/preview.bin

if [ -L "$input" ] || [ ! -f "$input" ] || [ ! -r "$input" ]; then
    printf '%s\n' "error: input.bin is missing or not a readable regular file" >&2
    exit 1
fi

if [ -e "$destination" ] || [ -L "$destination" ]; then
    printf '%s\n' "error: preview.bin already exists" >&2
    exit 1
fi

# Create the destination without replacing an existing entry.
set -o noclobber
if ! : > "$destination"; then
    exit 1
fi
set +o noclobber

if ! head -c 17 -- "$input" > "$destination"; then
    rm -f -- "$destination"
    exit 1
fi

exit 0
