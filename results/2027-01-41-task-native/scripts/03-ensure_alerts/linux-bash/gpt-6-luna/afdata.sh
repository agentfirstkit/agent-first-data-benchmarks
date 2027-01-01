#!/bin/bash

if (( $# < 1 )); then
    printf '%s\n' 'usage: solution.sh ROOT [ARGS...]' >&2
    exit 2
fi

root=$1
if [[ ! -d "$root" || -L "$root" ]]; then
    printf '%s\n' 'ROOT must be an existing directory' >&2
    exit 1
fi

file=$root/monitor.toml
if [[ ! -f "$file" || -L "$file" ]]; then
    printf '%s\n' 'ROOT/monitor.toml must be an existing regular file' >&2
    exit 1
fi

# Parsing the document and requiring its native type validates TOML syntax,
# field existence, and that the target is a boolean before any write.
if ! enabled=$(afdata read "$file" /delivery/alerts/enabled \
    --input-format toml --raw --require-type boolean); then
    exit 1
fi

case $enabled in
    true)
        exit 0
        ;;
    false)
        # The guarded scalar update preserves all bytes outside the value.
        if ! afdata set "$file" /delivery/alerts/enabled \
            --input-format toml --json true --require-existing \
            --require-type boolean --expect /delivery/alerts/enabled \
            --equals-json false; then
            exit 1
        fi
        exit 0
        ;;
    *)
        printf '%s\n' 'Unexpected boolean result' >&2
        exit 1
        ;;
esac
