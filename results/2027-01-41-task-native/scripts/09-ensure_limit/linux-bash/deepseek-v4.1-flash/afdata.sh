#!/bin/bash

if [ "$#" -lt 1 ]; then
    exit 1
fi

root=$1
engine="$root/engine.json"

if [ ! -d "$root" ] || [ ! -f "$engine" ]; then
    exit 1
fi

workers=$(afdata read "$engine" /limits/workers --raw --require-type integer) || exit 1

if [ "$workers" = "12" ]; then
    exit 0
fi

afdata set "$engine" /limits/workers --json 12 --require-existing >/dev/null || exit 1
exit 0
