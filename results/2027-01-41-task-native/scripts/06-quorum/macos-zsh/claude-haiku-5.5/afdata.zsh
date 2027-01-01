#!/bin/zsh -f
# Reconcile ROOT/state.json after a deployment vote.
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Exit 0 on success, nonzero on invalid input or failure (files unchanged).

fail() {
  print -u2 -- "solution.zsh: $1"
  exit 1
}

[ "$#" -ge 1 ] || fail "usage: solution.zsh ROOT"

root=$1
case $root in
  -*) root="./$root" ;;
esac

[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT is not a plain directory"

state="$root/state.json"
[ -f "$state" ] && [ ! -L "$state" ] || fail "state.json is not a regular file"

# Frozen state: succeed without reading votes or writing.
frozen_type=$(afdata type "$state" /frozen --raw) || fail "cannot read /frozen"
[ "$frozen_type" = boolean ] || fail "/frozen is not a boolean"
frozen=$(afdata bool equals "$state" /frozen --equals-json true --raw) || fail "cannot evaluate /frozen"
if [ "$frozen" = true ]; then
  exit 0
fi

# Validate and tally all three votes before any change.
approvals=0
vetoes=0
for name in a b c; do
  vote="$root/$name.json"
  [ -f "$vote" ] && [ ! -L "$vote" ] || fail "$name.json is not a regular file"

  root_type=$(afdata type "$vote" --raw) || fail "$name.json is not valid JSON"
  [ "$root_type" = object ] || fail "$name.json root is not an object"

  for key in approve veto; do
    key_type=$(afdata type "$vote" /$key --raw) || fail "$name.json lacks /$key"
    [ "$key_type" = boolean ] || fail "$name.json /$key is not a boolean"
  done

  approved=$(afdata bool equals "$vote" /approve --equals-json true --raw) || fail "cannot read $name.json /approve"
  vetoed=$(afdata bool equals "$vote" /veto --equals-json true --raw) || fail "cannot read $name.json /veto"

  if [ "$approved" = true ]; then
    approvals=$((approvals + 1))
  fi
  if [ "$vetoed" = true ]; then
    vetoes=$((vetoes + 1))
  fi
done

if [ "$vetoes" -gt 0 ]; then
  fail "vote vetoed"
fi

if [ "$approvals" -lt 2 ]; then
  exit 0
fi

# Majority approval: channel must already exist as a string.
channel_type=$(afdata type "$state" /channel --raw) || fail "state.json lacks /channel"
[ "$channel_type" = string ] || fail "/channel is not a string"

afdata set "$state" /channel stable --require-existing --require-type string >/dev/null || fail "cannot set /channel"

exit 0
