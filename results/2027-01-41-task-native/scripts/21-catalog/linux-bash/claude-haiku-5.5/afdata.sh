#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Publishes ROOT/catalog.json: a sorted JSON array of paths (relative to
# ROOT/drawings, "/" separators) of every regular file ending in ".svg"
# (case sensitive) under ROOT/drawings recursively, including hidden files.
# On any failure, an existing ROOT/catalog.json is left untouched.

export LC_ALL=C

die() {
    printf '%s\n' "$*" >&2
    exit 1
}

[ "$#" -ge 1 ] || die "usage: $0 ROOT"
root=$1
[ -n "$root" ] || die "ROOT is empty"
[ -d "$root" ] && [ ! -L "$root" ] || die "ROOT is not a directory: $root"

drawings=$root/drawings
[ -d "$drawings" ] && [ ! -L "$drawings" ] || die "missing directory: $drawings"

tmpd=$(mktemp -d "$root/.catalog-tmp.XXXXXX") || die "cannot create temp directory"
trap 'rm -rf -- "$tmpd"' EXIT
trap 'exit 1' HUP INT TERM

# afdata lists regular files only, sorted by code point, with JSON escaping.
# Output goes to a staged file; the previous report is only replaced below.
out=$tmpd/catalog.json
afdata file list "$drawings" --recursive --relative --suffix .svg --raw --to json > "$out" \
    || die "listing failed"

# Sanity-check the staged JSON array before publishing.
[ -s "$out" ] || die "empty listing output"
first=$(head -c 1 -- "$out") || die "cannot read staged output"
[ "$first" = "[" ] || die "staged output is not a JSON array"

mv -f -- "$out" "$root/catalog.json" || die "publish failed"
exit 0
