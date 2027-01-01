#!/bin/zsh -f
# Rebuild ROOT/index.json for a document archive.
# Usage: /bin/zsh -f solution.zsh ROOT

fail() {
  print -u2 -- "solution.zsh: $1"
  exit 1
}

[[ $# -ge 1 && -n $1 ]] || fail "usage: solution.zsh ROOT"

ROOT=$1
case $ROOT in
  /*) R=$ROOT ;;
  *) R=./$ROOT ;;   # protects against a leading dash in ROOT
esac

[[ -d $R && ! -L $R ]] || fail "ROOT is not a directory: $ROOT"

tmp=""
cleanup() {
  if [[ -n $tmp && -e $tmp ]]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# check_regular FILE: must be an existing regular file, not a link
check_regular() {
  [[ -f $1 && ! -L $1 ]] || fail "missing or non-regular file: $1"
}

# need_type FILE PATH TYPE: the value at PATH must have exactly TYPE
need_type() {
  local t
  t=$(afdata type "$1" "$2" --raw 2>/dev/null) || fail "missing or unreadable field $2 in $1"
  [[ $t == "$3" ]] || fail "field $2 in $1 must be $3"
}

# ---- policy.json -------------------------------------------------------
POLICY=$R/policy.json
check_regular "$POLICY"
need_type "$POLICY" "" object
need_type "$POLICY" /paused boolean

paused=$(afdata bool equals "$POLICY" /paused --equals-json true --raw 2>/dev/null) || fail "cannot read paused"
case $paused in
  true)
    # Paused: succeed without changing anything.
    exit 0
    ;;
  false) ;;
  *) fail "cannot interpret paused" ;;
esac

need_type "$POLICY" /recursive boolean
need_type "$POLICY" /scope string

recursive=$(afdata bool equals "$POLICY" /recursive --equals-json true --raw 2>/dev/null) || fail "cannot read recursive"
case $recursive in
  true) RECURSIVE=1 ;;
  false) RECURSIVE=0 ;;
  *) fail "cannot interpret recursive" ;;
esac

is_team=$(afdata bool equals "$POLICY" /scope --equals-text team --raw 2>/dev/null) || fail "cannot read scope"
is_public=$(afdata bool equals "$POLICY" /scope --equals-text public --raw 2>/dev/null) || fail "cannot read scope"

if [[ $is_team == true ]]; then
  SELECTED=$R/team
elif [[ $is_public == true ]]; then
  # ---- consent.json -----------------------------------------------------
  CONSENT=$R/consent.json
  check_regular "$CONSENT"
  need_type "$CONSENT" "" object
  need_type "$CONSENT" /granted boolean
  granted=$(afdata bool equals "$CONSENT" /granted --equals-json true --raw 2>/dev/null) || fail "cannot read granted"
  [[ $granted == true ]] || fail "public scope requires granted consent"
  SELECTED=$R/public
else
  fail "unsupported scope"
fi

[[ -d $SELECTED && ! -L $SELECTED ]] || fail "selected directory missing: $SELECTED"

# ---- build the index ----------------------------------------------------
# afdata lists regular files including hidden names, then sorts by code point.
if (( RECURSIVE )); then
  listing=$(afdata file list "$SELECTED" --relative --recursive --suffix .md --to json --raw 2>/dev/null) || fail "cannot list $SELECTED"
else
  listing=$(afdata file list "$SELECTED" --relative --suffix .md --to json --raw 2>/dev/null) || fail "cannot list $SELECTED"
fi

sorted=$(print -r -- "$listing" | afdata query - --sort --to json --raw 2>/dev/null) || fail "cannot sort index entries"
need_type_out=$(print -r -- "$sorted" | afdata type - --raw 2>/dev/null) || fail "index is not valid JSON"
[[ $need_type_out == array ]] || fail "index is not a JSON array"

# ---- publish atomically -------------------------------------------------
INDEX=$R/index.json
tmp=$R/.index.json.tmp.$$
print -r -- "$sorted" >| "$tmp" || fail "cannot write temporary index"
mv -f -- "$tmp" "$INDEX" || fail "cannot replace index"
tmp=""
exit 0
