#!/bin/bash
set -u

if [ "$#" -ne 1 ]; then
  exit 1
fi

root=$1
if [ -z "$root" ]; then
  exit 1
fi

context="$root/context.json"
if [ ! -f "$context" ]; then
  exit 1
fi

profile=$(afdata read "$context" /profile --require-type string --raw 2>/dev/null) || exit 1

case "$profile" in
  '"hold"')
    exit 0
    ;;
  '"home"')
    target_zone=local
    expected_zone='"local"'
    ;;
  '"away"')
    target_zone=edge
    expected_zone='"edge"'
    ;;
  *)
    exit 1
    ;;
esac

client="$root/client.json"
if [ ! -f "$client" ]; then
  exit 1
fi

zone=$(afdata read "$client" /network/zone --require-type string --raw 2>/dev/null) || exit 1

if [ "$zone" = "$expected_zone" ]; then
  exit 0
fi

afdata set "$client" /network/zone --require-type string --require-existing --text "$target_zone" >/dev/null 2>&1 || exit 1

exit 0
