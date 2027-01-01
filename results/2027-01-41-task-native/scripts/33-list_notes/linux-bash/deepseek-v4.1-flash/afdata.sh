#!/bin/bash
set -eu

if [ "$#" -ne 1 ] || [ -z "$1" ]; then
    exit 1
fi

root=$1

afdata file list --suffix .md --relative --replace \
    --output-file="$root/index.json" -- "$root/notes" >/dev/null
