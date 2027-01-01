#!/bin/bash

# Build ROOT/inventory.json from regular .txt files below ROOT/data.

if (( $# < 1 )); then
    printf 'usage: %s ROOT [ARGS...]\n' "$0" >&2
    exit 1
fi

root=$1
if [[ -z $root ]]; then
    printf 'ROOT must be a directory\n' >&2
    exit 1
fi
# Keep paths beginning with '-' unambiguous to external commands.
if [[ $root != /* ]]; then
    root=./$root
fi

data=$root/data
output=$root/inventory.json

if [[ ! -d $root || -L $root ]]; then
    printf 'ROOT must be a non-symlink directory\n' >&2
    exit 1
fi
if [[ ! -d $data || -L $data ]]; then
    printf 'ROOT/data must be a non-symlink directory\n' >&2
    exit 1
fi
if [[ -e $output || -L $output ]]; then
    if [[ ! -f $output || -L $output ]]; then
        printf 'inventory.json must be absent or a regular non-symlink file\n' >&2
        exit 1
    fi
fi

tmpdir=
cleanup() {
    if [[ -n $tmpdir ]]; then
        rm -rf -- "$tmpdir"
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmpdir=$(mktemp -d -- "$root/.inventory.XXXXXX")
if [[ $? -ne 0 || -z $tmpdir ]]; then
    printf 'could not create a staging directory\n' >&2
    exit 1
fi

# afdata lists regular files in sorted order and emits a JSON array with
# relative, slash-separated paths. Its serializer handles JSON escaping.
if ! afdata file list "$data" --recursive --relative --suffix .txt --to json --raw > "$tmpdir/inventory.json"; then
    printf 'could not enumerate and encode data paths\n' >&2
    exit 1
fi

if ! mv -f -- "$tmpdir/inventory.json" "$output"; then
    printf 'could not publish inventory.json\n' >&2
    exit 1
fi
exit 0
