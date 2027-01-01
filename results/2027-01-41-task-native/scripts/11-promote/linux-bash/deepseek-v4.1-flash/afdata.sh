#!/bin/bash

if [ "$#" -ne 1 ] || [ -z "$1" ]; then
    exit 1
fi

root=$1
if [ ! -d "$root" ] || [ -L "$root" ]; then
    exit 1
fi

ticket="$root/ticket.json"
case "$ticket" in
    -*) ticket="./$ticket" ;;
esac

if [ ! -f "$ticket" ] || [ -L "$ticket" ]; then
    exit 1
fi

if ! root_type=$(afdata type "$ticket" --raw 2>/dev/null); then
    exit 1
fi
if [ "$root_type" != object ]; then
    exit 1
fi

if ! afdata assert equals "$ticket" /approved --equals-json true >/dev/null 2>&1; then
    exit 1
fi

if ! afdata assert equals "$ticket" /state --equals-text ready >/dev/null 2>&1; then
    exit 1
fi

if ! history_type=$(afdata type "$ticket" /history --raw 2>/dev/null); then
    exit 1
fi
if [ "$history_type" != array ]; then
    exit 1
fi

if ! afdata edit "$ticket" \
    --set /state --text active \
    --add /history --text active \
    --unset /draft >/dev/null 2>&1; then
    exit 1
fi

exit 0
