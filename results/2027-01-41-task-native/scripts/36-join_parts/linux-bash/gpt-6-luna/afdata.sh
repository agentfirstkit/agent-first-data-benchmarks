#!/bin/bash

# Concatenate ROOT/first.bin and ROOT/second.bin into a new ROOT/bundle.bin.

if (( $# < 1 )); then
    exit 1
fi

root=$1
if [[ ! -d $root || -L $root ]]; then
    exit 1
fi
if ! cd -- "$root"; then
    exit 1
fi

# Validate every input and the destination before creating anything.
if [[ ! -f first.bin || -L first.bin || ! -f second.bin || -L second.bin ]]; then
    exit 1
fi
if [[ -e bundle.bin || -L bundle.bin ]]; then
    exit 1
fi

root_abs=$(pwd -P) || exit 1
tmpdir=
cleanup() {
    status=$?
    trap - EXIT
    if [[ -n $tmpdir ]]; then
        if ! rm -f -- "$tmpdir/payload"; then
            status=1
        fi
        if ! rmdir -- "$tmpdir"; then
            status=1
        fi
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmpdir=$(mktemp -d "$root_abs/.bundle.XXXXXXXX") || exit 1

# Use afdata's byte-preserving copy for the first input, then append the second
# input verbatim. Check both its exit status and the reported operation.
copy_result=$(afdata file copy "$root_abs/first.bin" "$tmpdir/payload" --under "$root_abs" --output plain)
copy_status=$?
if (( copy_status != 0 )); then
    exit 1
fi
if [[ $copy_result != *'result.code="file_copied"'* ]]; then
    exit 1
fi

if ! chmod 600 -- "$tmpdir/payload"; then
    exit 1
fi
if ! cat -- "$root_abs/second.bin" >> "$tmpdir/payload"; then
    exit 1
fi

# No concurrent writers are assumed; the destination was checked above.
if ! mv -- "$tmpdir/payload" "$root_abs/bundle.bin"; then
    exit 1
fi
exit 0
