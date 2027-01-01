#!/bin/bash
set -u

if [ "$#" -lt 1 ]; then
    exit 1
fi

root=$1
if [ -z "$root" ]; then
    exit 1
fi
case "$root" in
    /*)
        ;;
    *)
        root="./$root"
        ;;
esac

queue="$root/queue.json"
loads="$root/loads.json"

is_closed=$(afdata bool equals "$queue" /state --equals-text closed --raw) || exit 1
if [ "$is_closed" = true ]; then
    exit 0
fi

is_open=$(afdata bool equals "$queue" /state --equals-text open --raw) || exit 1
if [ "$is_open" = true ]; then
    state=open
else
    is_full=$(afdata bool equals "$queue" /state --equals-text full --raw) || exit 1
    if [ "$is_full" = true ]; then
        state=full
    else
        exit 1
    fi
fi

left=$(afdata read "$loads" /left --require-type integer --raw --to text) || exit 1
right=$(afdata read "$loads" /right --require-type integer --raw --to text) || exit 1
limit=$(afdata read "$loads" /limit --require-type integer --raw --to text) || exit 1

afdata assert compare "$loads" /left --gte 0 --lte 9999 >/dev/null || exit 1
afdata assert compare "$loads" /right --gte 0 --lte 9999 >/dev/null || exit 1
afdata assert compare "$loads" /limit --gte 0 --lte 9999 >/dev/null || exit 1

total=$((left + right))
if [ "$total" -ge "$limit" ]; then
    new_state=full
else
    new_state=open
fi

afdata set "$queue" /state --text "$new_state" \
    --expect /state --equals-text "$state" \
    --require-existing --require-type string >/dev/null || exit 1

exit 0
