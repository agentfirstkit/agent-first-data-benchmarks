#!/bin/bash

if (($# < 1)); then
    exit 2
fi

root=$1
if [[ ! -d "$root" ]]; then
    exit 1
fi

# Keep relative paths from being mistaken for afdata options.
case $root in
    /*) ;;
    *) root=./$root ;;
esac
file=$root/monitor.toml
if [[ ! -f "$file" ]]; then
    exit 1
fi

afdata set "$file" /delivery/alerts/enabled --json true \
    --input-format toml \
    --require-existing \
    --require-type boolean \
    --expect /delivery/alerts/enabled --equals-json false
status=$?
if ((status != 0)); then
    exit "$status"
fi
exit 0
