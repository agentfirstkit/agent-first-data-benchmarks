#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Upgrades legacy "mode" values to "modern" in app.json and worker.json
# when release.json has authorized == true and every legacy service is ready.
# All reads and writes go through afdata; unrelated bytes are preserved by
# afdata's scalar set. Nothing is written unless every check passes first.

fail() {
  print -u2 -- "error: $1"
  exit 1
}

# Run afdata; on failure print its output to stderr and exit 1.
# Sets AFD_OUT to the captured stdout (trailing newlines stripped).
afd() {
  AFD_OUT=$(afdata "$@" 2>/dev/null) || {
    print -u2 -- "afdata failed: $*"
    print -u2 -- "$AFD_OUT"
    exit 1
  }
}

[[ $# -ge 1 ]] || fail "usage: solution.zsh ROOT"
ROOT=$1

[[ -d $ROOT && ! -L $ROOT ]] || fail "ROOT is not a directory: $ROOT"

RELEASE=$ROOT/release.json
SERVICES=($ROOT/app.json $ROOT/worker.json)

check_regular() {
  [[ -f $1 && ! -L $1 ]] || fail "not a regular file: $1"
}

check_regular "$RELEASE"
for svc in $SERVICES; do
  check_regular "$svc"
done

# 1. release.json: authorized must be a boolean. False exits untouched.
afd read "$RELEASE" /authorized --raw --require-type boolean
auth=$AFD_OUT
case $auth in
  true) ;;
  false) exit 0 ;;
  *) fail "authorized is not a boolean" ;;
esac

# 2. Validate every service before any write.
to_upgrade=()
for svc in $SERVICES; do
  afd bool equals "$svc" /mode --equals-text modern --raw
  case $AFD_OUT in
    true) continue ;;  # already modern, nothing else to check
    false) ;;
    *) fail "invalid mode in $svc" ;;
  esac

  afd bool equals "$svc" /mode --equals-text legacy --raw
  case $AFD_OUT in
    true) ;;
    false) fail "mode must be legacy or modern in $svc" ;;
    *) fail "invalid mode in $svc" ;;
  esac

  afd bool equals "$svc" /ready --equals-json true --raw
  [[ $AFD_OUT == true ]] || fail "ready is not true in $svc"

  to_upgrade+=("$svc")
done

# 3. Write: only top-level mode scalars change; --expect guards each write.
for svc in $to_upgrade; do
  afd set "$svc" /mode --text modern --expect /mode --equals-text legacy --output-to stdout
done

exit 0
