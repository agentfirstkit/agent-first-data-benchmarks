#!/bin/bash
# Enable delivery.alerts.enabled in ROOT/monitor.toml.
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Fails unchanged when the file is missing, malformed, lacks the field,
# has a non-boolean value, or already has the value true.

fail() {
  printf '%s\n' "error: $1" >&2
  exit 1
}

if [ "$#" -lt 1 ]; then
  printf '%s\n' "usage: $0 ROOT [ARGS...]" >&2
  exit 2
fi

root=$1

# Keep option-like names from being parsed as flags by afdata.
case $root in
  -*) root=./$root ;;
esac

[ -d "$root" ] || fail "ROOT is not a directory"
[ ! -L "$root" ] || fail "ROOT is a link"

file=$root/monitor.toml
[ ! -L "$file" ] || fail "monitor.toml is a link"
[ -f "$file" ] || fail "monitor.toml is missing"
[ -r "$file" ] || fail "monitor.toml is not readable"
[ -w "$file" ] || fail "monitor.toml is not writable"

path=/delivery/alerts/enabled

# Parse and read the current value. Malformed TOML or a missing field fails here.
current=$(afdata read "$file" "$path" --raw) || fail "cannot read $path"

# Raw output of a JSON boolean is exactly true or false. Strings are quoted,
# and numbers are not words, so any other value is a wrong type.
case $current in
  true) fail "delivery.alerts.enabled is already true" ;;
  false) ;;
  *) fail "delivery.alerts.enabled is not a boolean" ;;
esac

# Write only if the value is still false (guards against races in the check).
out=$(afdata set "$file" "$path" --json true \
  --expect "$path" --equals-json false) || fail "cannot update monitor.toml"

case $out in
  *'"changed":true'*) ;;
  *) fail "monitor.toml was not changed" ;;
esac

# Verify the result.
check=$(afdata bool equals "$file" "$path" --equals-json true --raw) \
  || fail "cannot verify monitor.toml"
[ "$check" = true ] || fail "verification failed"

exit 0
