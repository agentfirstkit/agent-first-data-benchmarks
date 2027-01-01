#!/bin/bash
set -u

if [ "$#" -ne 2 ]; then
  exit 1
fi

root=$1
id=$2

if [ -z "$root" ] || [ ! -d "$root" ] || [ -L "$root" ]; then
  exit 1
fi

case "$root" in
  /*) file="$root/jobs.tsv" ;;
  *) file="./$root/jobs.tsv" ;;
esac

if [ ! -f "$file" ] || [ -L "$file" ]; then
  exit 1
fi

if afdata set "$file" /state \
    --where /id --equals-text="$id" --count 1 \
    --text done --input-format tsv \
    --max-input-bytes 1073741824 >/dev/null; then
  exit 0
fi
exit 1
