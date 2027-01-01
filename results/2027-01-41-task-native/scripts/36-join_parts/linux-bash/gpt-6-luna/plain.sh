#!/bin/bash

# ROOT is the first positional argument; later arguments are unused.
if [[ $# -lt 1 ]]; then
    printf 'Usage: %s ROOT [ARGS...]\n' "$0" >&2
    exit 2
fi

root=$1

# Validate the root and both source files before creating anything.
if [[ ! -d $root || -L $root ]]; then
    printf 'Invalid ROOT directory: %s\n' "$root" >&2
    exit 1
fi
if ! cd -- "$root"; then
    printf 'Cannot enter ROOT directory: %s\n' "$root" >&2
    exit 1
fi

if [[ ! -f first.bin || -L first.bin ]]; then
    printf 'Invalid input file: first.bin\n' >&2
    exit 1
fi
if [[ ! -f second.bin || -L second.bin ]]; then
    printf 'Invalid input file: second.bin\n' >&2
    exit 1
fi
if [[ -e bundle.bin || -L bundle.bin ]]; then
    printf 'Destination already exists: bundle.bin\n' >&2
    exit 1
fi

# noclobber makes destination creation fail rather than overwrite an existing path.
set -C
if ! cat -- first.bin second.bin > bundle.bin; then
    # The destination was absent at validation and is ours if it was created.
    if [[ -e bundle.bin && ! -L bundle.bin ]]; then
        if ! rm -- bundle.bin; then
            printf 'Could not remove incomplete bundle.bin\n' >&2
        fi
    fi
    printf 'Could not create bundle.bin\n' >&2
    exit 1
fi

exit 0
