#!/bin/bash

if (( $# != 1 )); then
    exit 2
fi

root=$1
if [[ -z $root || ! -d $root || -L $root ]]; then
    exit 2
fi

cd -- "$root" || exit 2

if [[ ! -d drawings || -L drawings ]]; then
    exit 2
fi

if [[ -e catalog.json || -L catalog.json ]]; then
    if [[ ! -f catalog.json || -L catalog.json ]]; then
        exit 2
    fi
fi

tmp=
cleanup() {
    status=$?
    trap - EXIT
    if [[ -n $tmp ]] && ! rm -f -- "$tmp"; then
        status=1
    fi
    exit "$status"
}
trap cleanup EXIT

LC_ALL=C
export LC_ALL

tmp=$(mktemp -- .catalog.json.tmp.XXXXXXXXXX) || exit 1
if ! afdata file list drawings --relative --recursive --suffix .svg --to json --raw > "$tmp"; then
    exit 1
fi

if ! mv -- "$tmp" catalog.json; then
    exit 1
fi
tmp=
exit 0
