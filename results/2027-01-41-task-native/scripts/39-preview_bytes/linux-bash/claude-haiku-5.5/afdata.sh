#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Creates ROOT/preview.bin holding the first 17 bytes of ROOT/input.bin.
# Refuses a missing or link input, a link or missing ROOT, or an existing destination.
# Extra ARGS are ignored. Nothing changes unless every check passes.

tmp=""
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

if [ "$#" -lt 1 ]; then
  printf '%s\n' 'usage: solution.sh ROOT [ARGS...]' >&2
  exit 2
fi

root=$1

if [ -L "$root" ] || [ ! -d "$root" ]; then
  printf '%s\n' 'error: ROOT must be a real directory' >&2
  exit 1
fi

src="$root/input.bin"
dst="$root/preview.bin"

if [ -L "$src" ] || [ ! -f "$src" ]; then
  printf '%s\n' 'error: input.bin must be a regular file' >&2
  exit 1
fi

if [ -e "$dst" ] || [ -L "$dst" ]; then
  printf '%s\n' 'error: preview.bin already exists' >&2
  exit 1
fi

tmp="$root/.preview.bin.$$.tmp"
if [ -e "$tmp" ] || [ -L "$tmp" ]; then
  tmp=""
  printf '%s\n' 'error: staging name in use' >&2
  exit 1
fi

# Noclobber creates the staging file with normal umask permissions.
(set -C; head -c 17 -- "$src" > "$tmp") || {
  printf '%s\n' 'error: cannot stage preview bytes' >&2
  exit 1
}

# Publish with afdata: copy refuses an existing destination and is confined to ROOT.
afdata file copy "$tmp" "$dst" --under "$root" > /dev/null
status=$?
if [ "$status" -ne 0 ]; then
  printf '%s\n' 'error: cannot publish preview.bin' >&2
  exit 1
fi

cmp -s -- "$tmp" "$dst" || {
  printf '%s\n' 'error: verification failed' >&2
  exit 1
}

rm -f -- "$tmp" || exit 1
tmp=""
exit 0
