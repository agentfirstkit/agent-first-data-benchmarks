#!/bin/bash

if [ "$#" -ne 3 ]; then
    exit 2
fi

ROOT=$1
OLD=$2
NEW=$3

if [ -z "$OLD" ]; then
    exit 1
fi

if [ ! -d "$ROOT" ] || [ -L "$ROOT" ]; then
    exit 1
fi

TARGET="$ROOT/message.txt"
case "$TARGET" in
    -*) TARGET="./$TARGET" ;;
esac

if [ ! -f "$TARGET" ] || [ -L "$TARGET" ]; then
    exit 1
fi

afdata text replace "$TARGET" --old="$OLD" --new="$NEW" --count 1 \
    --max-input-bytes 4294967296 --max-output-bytes 4294967296
status=$?
if [ "$status" -ne 0 ]; then
    exit "$status"
fi
exit 0
