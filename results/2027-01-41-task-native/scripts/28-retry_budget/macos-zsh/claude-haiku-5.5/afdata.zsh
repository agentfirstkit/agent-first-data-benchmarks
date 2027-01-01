#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# If ROOT/worker.json has boolean top-level "active" true, set the existing
# top-level integer "attempts" to 6 (bytes elsewhere are preserved).
# Validation happens before any write. Exit 0 on success, 1 otherwise.

emulate -L zsh
setopt err_return no_unset

fail() {
  print -u2 -- "solution.zsh: $1"
  exit 1
}

(( $# >= 1 )) || fail "usage: solution.zsh ROOT"

root=$1
[[ -n $root ]] || fail "ROOT is empty"
# Keep relative paths from being read as options by afdata.
if [[ $root != /* && $root == -* ]]; then
  root=./$root
fi

[[ -d $root && ! -L $root ]] || fail "ROOT is not a real directory: $root"

file=$root/worker.json
[[ -f $file && ! -L $file ]] || fail "worker.json is not a regular file: $file"

# Whole-document type check. Also rejects unparsable JSON and duplicate keys.
doc_type=$(afdata type "$file" --raw) || fail "cannot parse $file"
[[ $doc_type == object ]] || fail "top level is not an object"

# active must be a present boolean.
active_type=$(afdata type "$file" /active --raw) || fail "missing active"
[[ $active_type == boolean ]] || fail "active is not a boolean"

is_active=$(afdata bool equals "$file" /active --equals-json true --raw) || fail "cannot read active"
case $is_active in
  true) ;;
  false) exit 0 ;;
  *) fail "unexpected active value" ;;
esac

# attempts must be a present integer (rejects 1.0, 1e2, strings, null).
# The guarded set stages the change and publishes only if every check passes.
out=$(afdata set "$file" /attempts --json 6 \
  --require-existing --require-type integer \
  --when /active --equals-json true \
  --output-to stdout 2>&1) || {
  print -u2 -- "$out"
  fail "cannot set attempts in $file"
}

exit 0
