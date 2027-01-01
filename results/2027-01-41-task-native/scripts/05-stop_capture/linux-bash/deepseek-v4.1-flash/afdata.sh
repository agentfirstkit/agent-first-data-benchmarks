#!/bin/bash

if [ "$#" -lt 1 ] || [ -z "$1" ]; then
    exit 1
fi

root=$1
target="${root%/}/recording.yaml"

afdata set "$target" /audio/capture \
    --require-existing \
    --require-type boolean \
    --expect /audio/capture \
    --equals-json true \
    --json false
status=$?
exit "$status"
