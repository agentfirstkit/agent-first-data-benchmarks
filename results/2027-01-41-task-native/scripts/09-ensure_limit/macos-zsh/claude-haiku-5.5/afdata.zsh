#!/bin/zsh -f
# Ensure limits.workers in ROOT/engine.json is the JSON integer 12.
# Usage: /bin/zsh -f solution.zsh ROOT
# Exit 0 on success (including already 12). Nonzero on invalid input,
# leaving all files unchanged.

fail() {
  print -u2 -- "solution.zsh: error: $*"
  exit 1
}

(( $# == 1 )) || fail "usage: solution.zsh ROOT"

root=$1
[[ -n $root ]] || fail "ROOT is empty"
[[ -d $root && ! -L $root ]] || fail "ROOT is not a real directory: $root"

# A leading dash would be read as an option by afdata.
case $root in
  -*) root=./$root ;;
esac

file=$root/engine.json
ptr=/limits/workers

[[ -e $file || -L $file ]] || fail "engine.json missing"
[[ -f $file && ! -L $file ]] || fail "engine.json is not a regular file"

# Validate: parses as JSON, field exists, and is a JSON integer (afdata
# rejects 1.0, 1e2 and strings). Captures the current value.
cur=$(afdata read "$file" "$ptr" --input-format json --raw --require-type integer)
rc=$?
(( rc == 0 )) || fail "engine.json: $ptr missing, malformed, or not an integer"
[[ -n $cur ]] || fail "engine.json: empty value at $ptr"

if [[ $cur == 12 ]]; then
  exit 0
fi

# Update in place: afdata replaces only the scalar token, keeping all other bytes.
afdata set "$file" "$ptr" --json 12 --input-format json \
  --require-existing --require-type integer \
  --expect "$ptr" --equals-json "$cur" >/dev/null
rc=$?
(( rc == 0 )) || fail "engine.json: update failed"

# Verify the result.
new=$(afdata read "$file" "$ptr" --input-format json --raw --require-type integer)
rc=$?
(( rc == 0 )) || fail "engine.json: verification failed"
[[ $new == 12 ]] || fail "engine.json: verification mismatch"

exit 0
