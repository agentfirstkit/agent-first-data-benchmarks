#!/bin/bash

# Usage: /bin/bash solution.sh ROOT [ARGS...]
if (($# < 1)); then
    exit 1
fi

root=$1
context=$root/context.json

if [[ ! -d $root || ! -f $context ]]; then
    exit 1
fi

# Validate the document shape and required profile before making any change.
if ! afdata read "$context" --raw --require-type object >/dev/null; then
    exit 1
fi
if ! afdata read "$context" /profile --raw --require-type string >/dev/null; then
    exit 1
fi

if ! is_hold=$(afdata bool equals "$context" /profile --equals-json '"hold"' --raw); then
    exit 1
fi
if ! is_home=$(afdata bool equals "$context" /profile --equals-json '"home"' --raw); then
    exit 1
fi
if ! is_away=$(afdata bool equals "$context" /profile --equals-json '"away"' --raw); then
    exit 1
fi

if [[ $is_hold == true ]]; then
    exit 0
fi
if [[ $is_home == true ]]; then
    target=local
elif [[ $is_away == true ]]; then
    target=edge
else
    exit 1
fi

client=$root/client.json
if [[ ! -f $client ]]; then
    exit 1
fi

# Validate the complete client JSON and each required container/value type.
if ! afdata read "$client" --raw --require-type object >/dev/null; then
    exit 1
fi
if ! afdata read "$client" /network --raw --require-type object >/dev/null; then
    exit 1
fi
if ! afdata read "$client" /network/zone --raw --require-type string >/dev/null; then
    exit 1
fi

if ! already=$(afdata bool equals "$client" /network/zone --equals-json "\"$target\"" --raw); then
    exit 1
fi
if [[ $already == true ]]; then
    exit 0
fi

# afdata's scalar replacement preserves all bytes outside the existing value.
afdata set "$client" /network/zone --text "$target" --require-existing --require-type string >/dev/null || exit 1
exit 0
