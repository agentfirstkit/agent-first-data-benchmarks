#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Creates ROOT/bundle.bin = bytes of ROOT/first.bin followed by ROOT/second.bin.
# Refuses an existing destination. Validates everything before writing.

set -u

die() {
    printf '%s\n' "error: $1" >&2
    exit 1
}

[ "$#" -ge 1 ] || die "usage: solution.sh ROOT [ARGS...]"

root=$1
[ -n "$root" ] || die "ROOT must not be empty"
[ -d "$root" ] || die "ROOT is not a directory: $root"
[ ! -L "$root" ] || die "ROOT must not be a link: $root"

first="$root/first.bin"
second="$root/second.bin"
dest="$root/bundle.bin"

[ -f "$first" ] && [ ! -L "$first" ] || die "first.bin missing or not a regular file"
[ -r "$first" ] || die "first.bin not readable"
[ -f "$second" ] && [ ! -L "$second" ] || die "second.bin missing or not a regular file"
[ -r "$second" ] || die "second.bin not readable"

if [ -e "$dest" ] || [ -L "$dest" ]; then
    die "destination already exists: bundle.bin"
fi

# Create the destination exclusively (noclobber) so we never overwrite anything.
if ! ( set -C; : > "$dest" ) 2>/dev/null; then
    die "could not create destination exclusively: bundle.bin"
fi

# Concatenate bytes exactly; on failure remove only the file we created.
if ! cat -- "$first" "$second" > "$dest"; then
    rm -f -- "$dest"
    die "concatenation failed"
fi

exit 0
