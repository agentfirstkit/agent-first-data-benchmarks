#!/bin/bash
# Rebuild ROOT/index.json from the selected document directory.
# Usage: /bin/bash solution.sh ROOT [ARGS...]
set -u
LC_ALL=C
export LC_ALL

die() {
  printf '%s\n' "error: $*" >&2
  exit 1
}

[ "$#" -ge 1 ] || die "usage: solution.sh ROOT"
root=$1
case $root in
  -*) root=./$root ;;
esac

[ -d "$root" ] && [ ! -L "$root" ] || die "ROOT is not a directory: $root"

policy=$root/policy.json
[ -f "$policy" ] && [ ! -L "$policy" ] || die "missing policy.json"

# paused is required and must be boolean (afdata also rejects malformed JSON and duplicate keys)
paused=$(afdata read "$policy" /paused --require-type boolean --raw) || die "invalid paused in policy.json"
case $paused in
  true) exit 0 ;;
  false) ;;
  *) die "invalid paused value" ;;
esac

recursive=$(afdata read "$policy" /recursive --require-type boolean --raw) || die "invalid recursive in policy.json"
case $recursive in
  true|false) ;;
  *) die "invalid recursive value" ;;
esac

is_team=$(afdata bool equals "$policy" /scope --equals-json '"team"' --raw) || die "invalid scope in policy.json"
is_public=$(afdata bool equals "$policy" /scope --equals-json '"public"' --raw) || die "invalid scope in policy.json"

if [ "$is_team" = true ]; then
  selected=$root/team
elif [ "$is_public" = true ]; then
  consent=$root/consent.json
  [ -f "$consent" ] && [ ! -L "$consent" ] || die "missing consent.json"
  granted=$(afdata read "$consent" /granted --require-type boolean --raw) || die "invalid granted in consent.json"
  [ "$granted" = true ] || die "public scope not granted"
  selected=$root/public
else
  die "unsupported scope"
fi

[ -d "$selected" ] && [ ! -L "$selected" ] || die "selected directory missing: $selected"

index=$root/index.json
if [ -e "$index" ] || [ -L "$index" ]; then
  [ -f "$index" ] && [ ! -L "$index" ] || die "index.json exists and is not a regular file"
fi

# afdata lists sorted regular files (hidden names included), relative with / separators,
# filtered by literal suffix, and publishes the JSON array atomically.
if [ "$recursive" = true ]; then
  afdata file list "$selected" --relative --recursive --suffix .md --to json \
    --output-file "$index" --replace >/dev/null || die "failed to write index.json"
else
  afdata file list "$selected" --relative --suffix .md --to json \
    --output-file "$index" --replace >/dev/null || die "failed to write index.json"
fi

exit 0
