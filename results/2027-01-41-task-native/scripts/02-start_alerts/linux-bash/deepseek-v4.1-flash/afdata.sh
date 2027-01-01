#!/bin/bash
# Enable delivery.alerts.enabled in ROOT/monitor.toml, preserving all other bytes.

if [ "$#" -lt 1 ]; then
    exit 1
fi

root=$1
if [ -z "$root" ]; then
    exit 1
fi

file="$root/monitor.toml"
case "$file" in
    -*) file="./$file" ;;
esac

# Validate the document, path, and boolean type before making any change.
value=$(afdata read "$file" /delivery/alerts/enabled --input-format toml --require-type boolean --raw)
status=$?
if [ "$status" -ne 0 ]; then
    exit 1
fi

# Already enabled is an error and must leave the file unchanged.
if [ "$value" = true ]; then
    exit 1
fi
if [ "$value" != false ]; then
    exit 1
fi

# Flip the existing false boolean to true; the guard rejects any non-false value.
afdata set "$file" /delivery/alerts/enabled --input-format toml --json true \
    --require-type boolean --expect /delivery/alerts/enabled --equals-json false
status=$?
if [ "$status" -ne 0 ]; then
    exit 1
fi

exit 0
