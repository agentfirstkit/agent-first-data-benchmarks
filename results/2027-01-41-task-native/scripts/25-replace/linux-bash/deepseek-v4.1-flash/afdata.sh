#!/bin/bash
set -u

if [ "$#" -ne 3 ]; then
  printf 'usage: %s ROOT OLD NEW\n' "$0" >&2
  exit 2
fi

root=$1
old=$2
new=$3

if [ -z "$root" ]; then
  printf 'ROOT must not be empty\n' >&2
  exit 1
fi

if [ ! -d "$root" ] || [ -L "$root" ]; then
  printf 'ROOT is not a directory\n' >&2
  exit 1
fi

case "$root" in
  /*) file="$root/notes.txt" ;;
  *) file="./$root/notes.txt" ;;
esac

if [ ! -f "$file" ] || [ -L "$file" ]; then
  printf 'notes.txt is not a regular file\n' >&2
  exit 1
fi

if [ -z "$old" ]; then
  printf 'OLD must not be empty\n' >&2
  exit 1
fi

afdata text replace "$file" --old="$old" --new="$new" --count 1 >/dev/null
status=$?
if [ "$status" -ne 0 ]; then
  exit "$status"
fi

exit 0
