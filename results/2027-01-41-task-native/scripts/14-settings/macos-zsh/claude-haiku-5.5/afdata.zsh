#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Sets the boolean at /sync/enabled in ROOT/settings.json to true.
# A value that is already true leaves the file untouched.
# Invalid input exits nonzero before any file is changed.

emulate -L zsh
set -u

fail() {
  print -r -- "error: $1" >&2
  exit "${2:-1}"
}

[[ $# -eq 1 ]] || fail "expected exactly one argument: ROOT" 2

root=$1
[[ -n $root ]] || fail "ROOT must not be empty" 2
# Keep a leading dash from being read as an option by afdata.
if [[ $root == -* ]]; then
  root="./$root"
fi

[[ -d $root ]] || fail "ROOT is not a directory"
[[ ! -L $root ]] || fail "ROOT must not be a link"

settings="$root/settings.json"
[[ -e $settings ]] || fail "settings.json is missing"
[[ -f $settings ]] || fail "settings.json is not a regular file"
[[ ! -L $settings ]] || fail "settings.json must not be a link"

# Read the current value; this rejects malformed JSON, a missing path,
# and any value that is not a boolean.
current="$(afdata read "$settings" /sync/enabled --input-format json --raw --require-type boolean)" \
  || fail "/sync/enabled must be an existing boolean"

case $current in
  true)
    exit 0
    ;;
  false)
    ;;
  *)
    fail "unexpected boolean text from afdata"
    ;;
esac

# Replace false with true. --expect guards against a stale read, and
# --require-type checks the staged result before publication.
afdata set "$settings" /sync/enabled --input-format json --json true \
  --require-existing --require-type boolean \
  --expect /sync/enabled --equals-json false >/dev/null \
  || fail "could not update /sync/enabled"

verified="$(afdata read "$settings" /sync/enabled --input-format json --raw --require-type boolean)" \
  || fail "verification read failed"
[[ $verified == true ]] || fail "verification failed"

exit 0
