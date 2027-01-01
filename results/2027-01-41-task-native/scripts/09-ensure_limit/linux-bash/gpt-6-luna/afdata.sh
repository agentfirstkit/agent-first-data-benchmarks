#!/bin/bash

if (( $# < 1 )); then
    exit 1
fi

root=$1
if [[ -z $root || ! -d $root ]]; then
    exit 1
fi

if [[ $root == /* ]]; then
    file=$root/engine.json
else
    file=./$root/engine.json
fi

if [[ ! -f $file ]]; then
    exit 1
fi

workers=$(afdata read "$file" /limits/workers --raw --require-type integer)
status=$?
if (( status != 0 )); then
    exit "$status"
fi

if [[ $workers == 12 ]]; then
    exit 0
fi

afdata set "$file" /limits/workers --json 12 --require-existing --require-type integer
status=$?
if (( status != 0 )); then
    exit "$status"
fi
exit 0
