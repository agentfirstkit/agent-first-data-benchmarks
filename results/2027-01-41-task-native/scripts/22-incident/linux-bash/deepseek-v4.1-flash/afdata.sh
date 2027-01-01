#!/bin/bash
set -u

root=${1-}
[ -n "$root" ] || exit 1
ticket="$root/ticket.json"

# Require ticket.json to be a JSON object with a string phase field.
afdata read "$ticket" /phase --require-type string --raw >/dev/null 2>&1 || exit 1

is_closed=$(afdata bool equals "$ticket" /phase --equals-text closed --raw 2>/dev/null) || exit 1
if [ "$is_closed" = true ]; then
    exit 0
fi

is_open=$(afdata bool equals "$ticket" /phase --equals-text open --raw 2>/dev/null) || exit 1
is_paged=$(afdata bool equals "$ticket" /phase --equals-text paged --raw 2>/dev/null) || exit 1
if [ "$is_open" != true ] && [ "$is_paged" != true ]; then
    exit 1
fi

signals="$root/signals.json"
critical_true=$(afdata bool equals "$signals" /critical --equals-json true --raw 2>/dev/null) || exit 1
muted_true=$(afdata bool equals "$signals" /muted --equals-json true --raw 2>/dev/null) || exit 1

if [ "$muted_true" = true ]; then
    target=open
elif [ "$critical_true" = true ]; then
    target=paged
else
    east_true=$(afdata bool equals "$root/east.json" /down --equals-json true --raw 2>/dev/null) || exit 1
    west_true=$(afdata bool equals "$root/west.json" /down --equals-json true --raw 2>/dev/null) || exit 1
    if [ "$east_true" = true ] && [ "$west_true" = true ]; then
        target=paged
    else
        target=open
    fi
fi

# Leave the file untouched when its phase already matches the target.
if [ "$target" = open ]; then
    if [ "$is_open" = true ]; then
        exit 0
    fi
else
    if [ "$is_paged" = true ]; then
        exit 0
    fi
fi

# Moving from paged to open requires acknowledged === true.
if [ "$is_paged" = true ] && [ "$target" = open ]; then
    afdata assert equals "$ticket" /acknowledged --equals-json true >/dev/null 2>&1 || exit 1
fi

afdata set "$ticket" /phase --text "$target" >/dev/null 2>&1 || exit 1
exit 0
