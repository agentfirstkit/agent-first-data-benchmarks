#!/usr/bin/env bash

if (($# != 3)); then
    printf '%s\n' 'usage: solution.sh ROOT OLD NEW' >&2
    exit 2
fi

root=$1
old=$2
new=$3

if [[ -z $old ]]; then
    printf '%s\n' 'OLD must be nonempty' >&2
    exit 2
fi
if [[ ! -d $root ]]; then
    printf '%s\n' 'ROOT must be a directory' >&2
    exit 1
fi
if ! cd -- "$root"; then
    printf '%s\n' 'cannot enter ROOT' >&2
    exit 1
fi
if [[ ! -f message.txt || -L message.txt ]]; then
    printf '%s\n' 'ROOT/message.txt must be a regular file' >&2
    exit 1
fi

AFDATA_OLD=$old AFDATA_NEW=$new afdata text replace message.txt \
    --old-env AFDATA_OLD --new-env AFDATA_NEW --count 1 \
    --max-input-bytes 9007199254740991 \
    --max-output-bytes 9007199254740991
status=$?
if ((status != 0)); then
    exit "$status"
fi
exit 0
