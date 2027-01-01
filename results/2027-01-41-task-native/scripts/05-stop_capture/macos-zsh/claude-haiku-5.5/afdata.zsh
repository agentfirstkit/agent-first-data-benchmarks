#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Sets audio.capture from true to false in ROOT/recording.yaml.
# Validation runs first; the only write is one afdata scalar replacement,
# which preserves all other bytes (comments, CRLF, spacing, last line).

fail() {
  print -u2 -- "error: $1"
  exit 1
}

(( $# >= 1 )) || fail "usage: solution.zsh ROOT"

root=$1
[[ -n $root ]] || fail "ROOT is empty"
[[ -d $root && ! -L $root ]] || fail "ROOT must be a directory and not a link"

# Keep a relative ROOT starting with a dash from being read as an option.
base=$root
[[ $base == -* ]] && base=./$base

file=$base/recording.yaml
[[ -f $file && ! -L $file ]] || fail "recording.yaml must be a regular file and not a link"

# Parse the whole document: rejects malformed YAML, duplicate keys, bad UTF-8.
afdata get "$file" >/dev/null 2>&1 || fail "recording.yaml is malformed or has duplicate keys"

# The field must exist and be a boolean whose value is exactly true.
value=$(afdata read "$file" /audio/capture --raw --require-source-type boolean 2>/dev/null) \
  || fail "audio.capture is missing or not a boolean"
[[ $value == true ]] || fail "audio.capture is not true"

# Single scalar replacement, guarded by the same state check at write time.
afdata set "$file" /audio/capture --json false --require-source-type boolean \
  --expect /audio/capture --equals-json true >/dev/null 2>&1 \
  || fail "failed to set audio.capture to false"

# Confirm the result.
after=$(afdata read "$file" /audio/capture --raw --require-source-type boolean 2>/dev/null) \
  || fail "verification read failed"
[[ $after == false ]] || fail "verification failed: audio.capture is not false"

exit 0
