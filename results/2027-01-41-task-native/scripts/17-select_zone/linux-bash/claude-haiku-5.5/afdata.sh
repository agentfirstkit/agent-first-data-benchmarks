#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Reads "profile" from ROOT/context.json. For "hold" nothing changes.
# For "home" or "away", sets the existing string "network.zone" in
# ROOT/client.json to "local" or "edge" and keeps all other bytes intact.

die() {
  printf '%s\n' "error: $1" >&2
  exit 1
}

if [ "$#" -ne 1 ]; then
  printf '%s\n' "usage: $0 ROOT" >&2
  exit 2
fi

root=$1
case $root in
  /*) ;;
  *) root=./$root ;;
esac

[ -d "$root" ] && [ ! -L "$root" ] || die "ROOT is not a real directory"

ctx=$root/context.json
client=$root/client.json

[ -f "$ctx" ] && [ ! -L "$ctx" ] || die "missing regular context.json"

# Whole-document validity (malformed JSON, duplicate keys) is checked by afdata.
afdata get "$ctx" >/dev/null 2>&1 || die "context.json is malformed"

# Profile must be a string. Compare exactly with bool equals (no $(...) newline stripping).
afdata read "$ctx" /profile --require-type string >/dev/null 2>&1 \
  || die "profile missing or not a string"

hold=$(afdata bool equals "$ctx" /profile --equals-text hold --raw) \
  || die "cannot compare profile"
if [ "$hold" = true ]; then
  exit 0
fi

home=$(afdata bool equals "$ctx" /profile --equals-text home --raw) \
  || die "cannot compare profile"
away=$(afdata bool equals "$ctx" /profile --equals-text away --raw) \
  || die "cannot compare profile"

if [ "$home" = true ]; then
  zone=local
elif [ "$away" = true ]; then
  zone=edge
else
  die "unsupported profile"
fi

[ -f "$client" ] && [ ! -L "$client" ] || die "missing regular client.json"

afdata get "$client" >/dev/null 2>&1 || die "client.json is malformed"
afdata read "$client" /network --require-type object >/dev/null 2>&1 \
  || die "network missing or not an object"
afdata read "$client" /network/zone --require-type string >/dev/null 2>&1 \
  || die "network.zone missing or not a string"

current=$(afdata bool equals "$client" /network/zone --equals-text "$zone" --raw) \
  || die "cannot compare network.zone"
if [ "$current" = true ]; then
  exit 0
fi

afdata set "$client" /network/zone --text "$zone" >/dev/null 2>&1 \
  || die "failed to update client.json"

check=$(afdata bool equals "$client" /network/zone --equals-text "$zone" --raw) \
  || die "cannot verify network.zone"
[ "$check" = true ] || die "verification failed"

exit 0
