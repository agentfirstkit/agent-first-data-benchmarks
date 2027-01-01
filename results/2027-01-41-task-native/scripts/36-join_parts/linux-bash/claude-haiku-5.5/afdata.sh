#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Creates ROOT/bundle.bin = bytes of ROOT/first.bin followed by ROOT/second.bin.
set -u

fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

[ "$#" -ge 1 ] || fail "usage: solution.sh ROOT"
root_arg=$1

[ -n "$root_arg" ] || fail "ROOT is empty"
[ ! -L "$root_arg" ] || fail "ROOT is a link"
[ -d "$root_arg" ] || fail "ROOT is not a directory"
root=$(cd -- "$root_arg" && pwd -P) || fail "cannot enter ROOT"
[ -n "$root" ] || fail "cannot resolve ROOT"

first="$root/first.bin"
second="$root/second.bin"
dest="$root/bundle.bin"

for f in "$first" "$second"; do
  [ ! -L "$f" ] || fail "input is a link: ${f##*/}"
  [ -f "$f" ] || fail "missing regular input: ${f##*/}"
  [ -r "$f" ] || fail "unreadable input: ${f##*/}"
done

[ ! -e "$dest" ] && [ ! -L "$dest" ] || fail "destination already exists: bundle.bin"

tmp=
dest_created=0
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

tmp="$root/.bundle.tmp.$$.$RANDOM"
[ ! -e "$tmp" ] || fail "temporary name collision"
set -C
cat -- "$first" "$second" > "$tmp" || fail "concatenation failed"
set +C
[ -f "$tmp" ] || fail "temporary file missing"

# Publish via afdata: exact-destination copy, refuses an existing target,
# constrained to ROOT, with content verification before installation.
afdata file copy "$tmp" "$dest" --under "$root" --verify-content >/dev/null
rc=$?
if [ "$rc" -ne 0 ]; then
  # Remove a partial destination this run may have produced.
  [ -e "$dest" ] && rm -f -- "$dest"
  fail "afdata file copy failed (exit $rc)"
fi

[ -f "$dest" ] && [ ! -L "$dest" ] || fail "bundle.bin was not created"

s1=$(wc -c < "$first") || fail "size check failed"
s2=$(wc -c < "$second") || fail "size check failed"
sd=$(wc -c < "$dest") || fail "size check failed"
[ $(( s1 + s2 )) -eq $(( sd )) ] || fail "size mismatch after publish"

exit 0
