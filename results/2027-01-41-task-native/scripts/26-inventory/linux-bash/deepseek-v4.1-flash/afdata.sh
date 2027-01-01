#!/bin/bash

if [ "$#" -ne 1 ]; then
    exit 1
fi

root=$1
if [ -z "$root" ]; then
    exit 1
fi

if [ ! -d "$root" ] || [ ! -d "$root/data" ] || [ -L "$root/data" ]; then
    exit 1
fi

afdata file list "$root/data" \
    --recursive \
    --relative \
    --suffix .txt \
    --to json \
    --output-file "$root/inventory.json" \
    --replace \
    --under "$root"
status=$?
if [ "$status" -ne 0 ]; then
    exit 1
fi

exit 0
