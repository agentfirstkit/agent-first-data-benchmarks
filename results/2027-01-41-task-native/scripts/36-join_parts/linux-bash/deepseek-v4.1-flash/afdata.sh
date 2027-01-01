#!/bin/bash
set -u

if [ "$#" -ne 1 ]; then
    exit 1
fi

root=$1
first="$root/first.bin"
second="$root/second.bin"
dest="$root/bundle.bin"

# Validate ROOT itself: an existing real directory, not a link.
if [ -L "$root" ] || [ ! -d "$root" ]; then
    exit 1
fi

# Validate both source files before making any change.
for src in "$first" "$second"; do
    if [ -L "$src" ] || [ ! -f "$src" ] || [ ! -r "$src" ]; then
        exit 1
    fi
done

# Refuse an existing destination entry (including a dangling link).
if [ -e "$dest" ] || [ -L "$dest" ]; then
    exit 1
fi

tmp=""
cleanup() {
    if [ -n "${tmp:-}" ]; then
        afdata file remove "$tmp" >/dev/null 2>&1 || rm -f -- "$tmp" >/dev/null 2>&1
    fi
}
trap cleanup EXIT

tmp=$(mktemp -- "$root/.bundle.bin.tmp.XXXXXX") || exit 1

# Concatenate the exact bytes of first.bin, then second.bin.
cat -- "$first" > "$tmp" || exit 1
cat -- "$second" >> "$tmp" || exit 1

# Atomically publish the result, refusing an existing destination.
afdata file rename "$tmp" "$dest" --under "$root" >/dev/null || exit 1
tmp=""
exit 0
