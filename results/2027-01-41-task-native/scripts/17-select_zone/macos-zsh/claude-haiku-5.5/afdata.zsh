#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Profile hold: no change. Profile home/away: set network.zone in client.json
# to local/edge, preserving all unrelated bytes. context.json is only read.

emulate -L zsh

fail() {
  print -u2 -- "error: $1"
  exit 1
}

if (( $# != 1 )); then
  fail "expected exactly one argument: ROOT"
fi

root=$1
case $root in
  -*) root=./$root ;;
esac

[[ -d $root && ! -L $root ]] || fail "ROOT must be a real directory"

# ---- context.json: read only ----
ctx=$root/context.json
[[ -f $ctx && ! -L $ctx ]] || fail "context.json must be a regular file"

ctype=$(afdata type "$ctx" "" --raw 2>/dev/null) || fail "context.json is missing or malformed JSON"
[[ $ctype == object ]] || fail "context.json root must be an object"

ptype=$(afdata type "$ctx" /profile --raw 2>/dev/null) || fail "context.json has no profile key"
[[ $ptype == string ]] || fail "profile must be a string"

profile=""
for cand in hold home away; do
  ans=$(afdata bool equals "$ctx" /profile --equals-text "$cand" --raw 2>/dev/null) || fail "cannot read profile"
  if [[ $ans == true ]]; then
    profile=$cand
    break
  fi
done
[[ -n $profile ]] || fail "unsupported profile"

if [[ $profile == hold ]]; then
  exit 0
fi

case $profile in
  home) want=local ;;
  away) want=edge ;;
esac

# ---- client.json: validate everything before any write ----
cl=$root/client.json
[[ -f $cl && ! -L $cl ]] || fail "client.json must be a regular file"

cltype=$(afdata type "$cl" "" --raw 2>/dev/null) || fail "client.json is missing or malformed JSON"
[[ $cltype == object ]] || fail "client.json root must be an object"

ntype=$(afdata type "$cl" /network --raw 2>/dev/null) || fail "client.json has no network key"
[[ $ntype == object ]] || fail "network must be an object"

ztype=$(afdata type "$cl" /network/zone --raw 2>/dev/null) || fail "client.json has no network.zone key"
[[ $ztype == string ]] || fail "network.zone must be a string"

ans=$(afdata bool equals "$cl" /network/zone --equals-text "$want" --raw 2>/dev/null) || fail "cannot compare network.zone"
if [[ $ans == true ]]; then
  exit 0
fi

# ---- single scalar replacement; surrounding bytes are preserved by afdata ----
afdata set "$cl" /network/zone --text "$want" --require-existing --require-type string >/dev/null 2>&1 \
  || fail "failed to set network.zone"

ans=$(afdata bool equals "$cl" /network/zone --equals-text "$want" --raw 2>/dev/null) || fail "cannot verify network.zone"
[[ $ans == true ]] || fail "network.zone verification failed"

exit 0
