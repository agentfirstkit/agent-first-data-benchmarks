#!/bin/bash

# Generate ROOT/ready.json from ROOT/jobs.csv.
if (($# < 1)); then
    printf '%s\n' 'usage: solution.sh ROOT [ARGS...]' >&2
    exit 2
fi

root=$1
if [[ ! -d $root ]]; then
    printf '%s\n' 'ROOT must be a directory' >&2
    exit 1
fi
if ! cd -- "$root"; then
    printf '%s\n' 'cannot enter ROOT' >&2
    exit 1
fi

if [[ ! -f jobs.csv || -L jobs.csv ]]; then
    printf '%s\n' 'jobs.csv must be a regular file' >&2
    exit 1
fi
if [[ -e ready.json || -L ready.json ]]; then
    if [[ ! -f ready.json || -L ready.json ]]; then
        printf '%s\n' 'ready.json must be a regular file if it exists' >&2
        exit 1
    fi
fi

# Parse and validate the complete CSV before creating a staging file.
if ! afdata query jobs.csv --input-format csv \
    --require-column id --require-column state --require-column title \
    --where /state --equals-text ready \
    --field id --at /id --field title --at /title \
    --raw --to json >/dev/null; then
    exit 1
fi

stage=
cleanup() {
    if [[ -n $stage ]]; then
        rm -f -- "$stage"
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

stage=$(mktemp -- ./.ready.json.XXXXXXXXXX) || exit 1
if ! afdata query jobs.csv --input-format csv \
    --require-column id --require-column state --require-column title \
    --where /state --equals-text ready \
    --field id --at /id --field title --at /title \
    --raw --to json >"$stage"; then
    exit 1
fi

if ! mv -f -- "$stage" ready.json; then
    exit 1
fi
stage=
exit 0
