#!/bin/bash
set -u

if [ "$#" -ne 1 ]; then
    exit 1
fi

root=$1
if [ -z "$root" ]; then
    exit 1
fi

afdata file stage \
    --destination "$root/stage" \
    --directory "$root/build" \
    --recursive \
    --suffix .zip \
    --require-count 2 \
    --max-input-bytes 1099511627776 \
    --under "$root"
status=$?
if [ "$status" -ne 0 ]; then
    exit "$status"
fi
exit 0
