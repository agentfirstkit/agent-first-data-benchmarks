#!/bin/zsh

if [ "$#" -lt 1 ] || [ -z "$1" ]; then
    exit 1
fi

root=$1
ticket="$root/ticket.json"

# The ticket phase must be a string. A closed ticket succeeds immediately.
phase_closed=$(afdata bool equals "$ticket" /phase --equals-text closed --raw)
rc=$?
if [ "$rc" -ne 0 ]; then
    exit "$rc"
fi
if [ "$phase_closed" = true ]; then
    exit 0
fi
if [ "$phase_closed" != false ]; then
    exit 1
fi

phase_open=$(afdata bool equals "$ticket" /phase --equals-text open --raw)
rc=$?
if [ "$rc" -ne 0 ]; then
    exit "$rc"
fi
if [ "$phase_open" != true ] && [ "$phase_open" != false ]; then
    exit 1
fi

phase_paged=$(afdata bool equals "$ticket" /phase --equals-text paged --raw)
rc=$?
if [ "$rc" -ne 0 ]; then
    exit "$rc"
fi
if [ "$phase_paged" != true ] && [ "$phase_paged" != false ]; then
    exit 1
fi

if [ "$phase_open" = true ]; then
    current=open
elif [ "$phase_paged" = true ]; then
    current=paged
else
    exit 1
fi

# Both signal flags are required and must be booleans.
critical=$(afdata read "$root/signals.json" /critical --require-type boolean --raw)
rc=$?
if [ "$rc" -ne 0 ]; then
    exit "$rc"
fi
if [ "$critical" != true ] && [ "$critical" != false ]; then
    exit 1
fi

muted=$(afdata read "$root/signals.json" /muted --require-type boolean --raw)
rc=$?
if [ "$rc" -ne 0 ]; then
    exit "$rc"
fi
if [ "$muted" != true ] && [ "$muted" != false ]; then
    exit 1
fi

if [ "$muted" = true ]; then
    target=open
elif [ "$critical" = true ]; then
    target=paged
else
    # Neither flag is true: both sensors are required and must report down.
    east_down=$(afdata read "$root/east.json" /down --require-type boolean --raw)
    rc=$?
    if [ "$rc" -ne 0 ]; then
        exit "$rc"
    fi
    if [ "$east_down" != true ] && [ "$east_down" != false ]; then
        exit 1
    fi

    west_down=$(afdata read "$root/west.json" /down --require-type boolean --raw)
    rc=$?
    if [ "$rc" -ne 0 ]; then
        exit "$rc"
    fi
    if [ "$west_down" != true ] && [ "$west_down" != false ]; then
        exit 1
    fi

    if [ "$east_down" = true ] && [ "$west_down" = true ]; then
        target=paged
    else
        target=open
    fi
fi

# Closing a paged alert requires an explicit boolean acknowledgement.
if [ "$current" = paged ] && [ "$target" = open ]; then
    acknowledged=$(afdata read "$ticket" /acknowledged --require-type boolean --raw)
    rc=$?
    if [ "$rc" -ne 0 ]; then
        exit "$rc"
    fi
    if [ "$acknowledged" != true ]; then
        exit 1
    fi
fi

if [ "$current" = "$target" ]; then
    exit 0
fi

# Replace only the top-level phase scalar token.
afdata set "$ticket" /phase --text "$target" >/dev/null
rc=$?
if [ "$rc" -ne 0 ]; then
    exit "$rc"
fi
exit 0
