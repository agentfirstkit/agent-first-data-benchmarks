#!/bin/bash
set -u

if [ "$#" -ne 1 ]; then
  exit 1
fi

root=$1
if [ -z "$root" ]; then
  exit 1
fi

case "$root" in
  -*)
    settings="./$root/settings.json"
    ;;
  *)
    settings="$root/settings.json"
    ;;
esac

afdata set "$settings" /sync/enabled --require-existing --require-source-type boolean --json true >/dev/null
status=$?
if [ "$status" -ne 0 ]; then
  exit "$status"
fi
exit 0
