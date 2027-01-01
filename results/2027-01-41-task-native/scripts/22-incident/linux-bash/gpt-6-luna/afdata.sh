#!/bin/bash

if (($# < 1)); then
    printf '%s\n' 'usage: solution.sh ROOT [ARGS...]' >&2
    exit 1
fi

root=$1
if [[ $root != /* ]]; then
    root=./$root
fi

ticket=$root/ticket.json
signals=$root/signals.json

# Validate the ticket document and its required top-level field.
ticket_type=$(afdata type "$ticket" --raw) || exit 1
[[ $ticket_type == object ]] || exit 1
phase=$(afdata read "$ticket" /phase --raw --to text --require-type string) || exit 1

if [[ $phase == closed ]]; then
    exit 0
fi
if [[ $phase != open && $phase != paged ]]; then
    exit 1
fi

# The signals object is required for every non-closed ticket.
signals_type=$(afdata type "$signals" --raw) || exit 1
[[ $signals_type == object ]] || exit 1
critical=$(afdata read "$signals" /critical --raw --to text --require-type boolean) || exit 1
muted=$(afdata read "$signals" /muted --raw --to text --require-type boolean) || exit 1

if [[ $muted == true ]]; then
    target=open
elif [[ $critical == true ]]; then
    target=paged
else
    east=$root/east.json
    west=$root/west.json

    east_type=$(afdata type "$east" --raw) || exit 1
    [[ $east_type == object ]] || exit 1
    east_down=$(afdata read "$east" /down --raw --to text --require-type boolean) || exit 1

    west_type=$(afdata type "$west" --raw) || exit 1
    [[ $west_type == object ]] || exit 1
    west_down=$(afdata read "$west" /down --raw --to text --require-type boolean) || exit 1

    if [[ $east_down == true && $west_down == true ]]; then
        target=paged
    else
        target=open
    fi
fi

if [[ $phase == paged && $target == open ]]; then
    acknowledged=$(afdata read "$ticket" /acknowledged --raw --to text --require-type boolean) || exit 1
    [[ $acknowledged == true ]] || exit 1
fi

if [[ $phase == "$target" ]]; then
    exit 0
fi

afdata set "$ticket" /phase --text "$target" --require-existing --require-type string --expect /phase --equals-text "$phase"
status=$?
exit "$status"
