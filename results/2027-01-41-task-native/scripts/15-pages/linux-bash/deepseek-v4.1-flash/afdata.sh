#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 1 ] || [ -z "$1" ]; then
  exit 1
fi

root=$1
input="$root/feed.jsonl"
output="$root/names.json"

if ! afdata validate --contract event-stream -- "$input" >/dev/null 2>&1; then
  exit 1
fi

if ! afdata query \
  --from-events="$input" \
  --uncounted-events \
  --items /rows \
  --require /active --type boolean \
  --require /name --type nonempty-string \
  --where /active --equals-json true \
  --select /name \
  --nonempty \
  --unique \
  --sort \
  --to json \
  --output-file="$output" \
  --replace >/dev/null 2>&1; then
  exit 1
fi

exit 0
