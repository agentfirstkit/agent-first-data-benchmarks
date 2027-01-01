#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Upgrades legacy service modes to "modern" in ROOT/app.json and ROOT/worker.json
# when ROOT/release.json has authorized == true and every legacy service has ready == true.
# All inputs are validated before any file is changed.

LC_ALL=C

fail() {
  printf '%s\n' "error: $*" >&2
  exit 1
}

if [ "$#" -lt 1 ]; then
  fail "usage: $0 ROOT [ARGS...]"
fi

root=$1
[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT is not a directory: $root"

release="$root/release.json"
app="$root/app.json"
worker="$root/worker.json"

# Verify a path is a regular, non-link file.
check_regular() {
  [ -f "$1" ] && [ ! -L "$1" ] || fail "not a regular file: $1"
}

check_regular "$release"

# Release gate: authorized must be a boolean.
rtype=$(afdata type "$release" /authorized --raw 2>/dev/null) || fail "cannot read /authorized in release.json"
[ "$rtype" = boolean ] || fail "authorized is not a boolean"

auth=$(afdata bool equals "$release" /authorized --equals-json true --raw 2>/dev/null) \
  || fail "cannot evaluate authorized"
case $auth in
  true) ;;
  false) exit 0 ;;
  *) fail "unexpected authorized value" ;;
esac

# Per-service validation. Sets SVC_LEGACY=1 for legacy services, 0 for modern.
SVC_LEGACY=0
validate_service() {
  local f=$1 t m r
  check_regular "$f"

  t=$(afdata type "$f" /mode --raw 2>/dev/null) || fail "cannot read /mode in $f"
  [ "$t" = string ] || fail "mode is not a string in $f"

  m=$(afdata bool equals "$f" /mode --equals-text modern --raw 2>/dev/null) \
    || fail "cannot compare mode in $f"
  if [ "$m" = true ]; then
    SVC_LEGACY=0
    return 0
  fi

  m=$(afdata bool equals "$f" /mode --equals-text legacy --raw 2>/dev/null) \
    || fail "cannot compare mode in $f"
  [ "$m" = true ] || fail "mode is neither legacy nor modern in $f"

  r=$(afdata type "$f" /ready --raw 2>/dev/null) || fail "legacy service lacks ready in $f"
  [ "$r" = boolean ] || fail "ready is not a boolean in $f"
  r=$(afdata bool equals "$f" /ready --equals-json true --raw 2>/dev/null) \
    || fail "cannot read ready in $f"
  [ "$r" = true ] || fail "legacy service is not ready in $f"

  SVC_LEGACY=1
  return 0
}

validate_service "$app"
app_legacy=$SVC_LEGACY
validate_service "$worker"
worker_legacy=$SVC_LEGACY

# All validation passed; now write only the legacy services.
upgrade_service() {
  local f=$1
  afdata set "$f" /mode --expect /mode --equals-text legacy --text modern >/dev/null \
    || fail "failed to update $f"
  # Confirm the write landed.
  local m
  m=$(afdata bool equals "$f" /mode --equals-text modern --raw 2>/dev/null) || fail "cannot verify $f"
  [ "$m" = true ] || fail "verification failed for $f"
}

if [ "$app_legacy" = 1 ]; then
  upgrade_service "$app"
fi
if [ "$worker_legacy" = 1 ]; then
  upgrade_service "$worker"
fi

exit 0
