#!/bin/bash

# Usage: solution.sh ROOT OLD NEW
if (( $# != 3 )); then
    printf '%s\n' 'usage: solution.sh ROOT OLD NEW' >&2
    exit 2
fi

root=$1
old=$2
new=$3

if [[ -z $root || -z $old || $old == *$'\n'* || $new == *$'\n'* ]]; then
    printf '%s\n' 'invalid arguments' >&2
    exit 2
fi

if ! cd -- "$root"; then
    printf '%s\n' 'invalid root directory' >&2
    exit 1
fi

if [[ ! -f notice.txt || -L notice.txt || ! -r notice.txt ]]; then
    printf '%s\n' 'notice.txt must be a readable regular file' >&2
    exit 1
fi

# The input is guaranteed to contain no NUL, so an EOF-delimited read captures
# every byte, including trailing newlines. A successful read would mean NUL.
data=
if IFS= read -r -d '' data < notice.txt; then
    printf '%s\n' 'notice.txt contains NUL' >&2
    exit 1
else
    read_status=$?
    if (( read_status != 1 )); then
        printf '%s\n' 'could not read notice.txt' >&2
        exit 1
    fi
fi

rest=$data
output=
count=0
while [[ $rest == *"$old"* ]]; do
    prefix=${rest%%"$old"*}
    output+=$prefix
    output+=$new
    rest=${rest#*"$old"}
    ((count += 1))
done
output+=$rest

if (( count != 2 )); then
    printf '%s\n' 'notice.txt must contain exactly two matches' >&2
    exit 1
fi

# If replacement is byte-identical, avoid replacing the file unnecessarily.
if [[ $output == "$data" ]]; then
    exit 0
fi

if ! tmp=$(mktemp -- .notice.txt.XXXXXXXXXX); then
    printf '%s\n' 'could not create temporary file' >&2
    exit 1
fi

if ! printf '%s' "$output" > "$tmp"; then
    rm -f -- "$tmp"
    printf '%s\n' 'could not write temporary file' >&2
    exit 1
fi

if ! chmod --reference=notice.txt -- "$tmp"; then
    rm -f -- "$tmp"
    printf '%s\n' 'could not preserve file mode' >&2
    exit 1
fi

if ! mv -f -- "$tmp" notice.txt; then
    rm -f -- "$tmp"
    printf '%s\n' 'could not replace notice.txt' >&2
    exit 1
fi

exit 0
