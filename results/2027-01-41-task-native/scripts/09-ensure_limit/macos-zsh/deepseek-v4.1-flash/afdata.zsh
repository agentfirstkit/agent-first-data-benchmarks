#!/bin/zsh

if [ "$#" -ne 1 ]; then
  exit 2
fi

root=$1
if [[ -z "$root" || ! -d "$root" ]]; then
  exit 1
fi

file="$root/engine.json"
if [[ "$file" != /* ]]; then
  file="./$file"
fi

if [[ ! -f "$file" ]]; then
  exit 1
fi

if ! value=$(afdata read "$file" /limits/workers --require-type integer --raw 2>/dev/null); then
  exit 1
fi

if [[ "$value" == "12" ]]; then
  exit 0
fi

if ! afdata set "$file" /limits/workers --json 12 --require-existing --require-type integer >/dev/null 2>&1; then
  exit 1
fi

exit 0
