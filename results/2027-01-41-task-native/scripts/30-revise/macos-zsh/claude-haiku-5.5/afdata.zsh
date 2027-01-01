#!/bin/zsh -f
# Usage: solution.zsh ROOT OLD NEW
# Replaces the single non-overlapping occurrence of literal OLD in ROOT/message.txt
# with literal NEW. Any other match count or invalid UTF-8 leaves files unchanged.

emulate -L zsh
setopt err_return no_unset

fail() {
  print -u2 -- "error: $1"
  exit 1
}

if (( $# != 3 )); then
  print -u2 -- "usage: solution.zsh ROOT OLD NEW"
  exit 2
fi

root=$1
old=$2
new=$3

[[ -n $old ]] || fail "OLD must be nonempty"

# Root must be a real directory (not a link).
[[ -L $root ]] && fail "ROOT must not be a link"
[[ -d $root ]] || fail "ROOT is not a directory"

target=$root/message.txt
[[ -L $target ]] && fail "message.txt must not be a link"
[[ -f $target ]] || fail "message.txt is not a regular file"
[[ -r $target && -w $target ]] || fail "message.txt is not readable and writable"

# Pass literal texts through the environment so leading dashes and newlines are safe.
export AFD_SOLUTION_OLD=$old
export AFD_SOLUTION_NEW=$new

# Step 1: validate UTF-8 and count matches without changing anything.
afdata text find "$target" --text-env AFD_SOLUTION_OLD --count 1 --output-to stdout >/dev/null
rc=$?
(( rc == 0 )) || fail "match count is not exactly one, or file is not valid UTF-8"

# Step 2: replace exactly one match; afdata stages the change and refuses any other count.
afdata text replace "$target" --old-env AFD_SOLUTION_OLD --new-env AFD_SOLUTION_NEW --count 1 --output-to stdout >/dev/null
rc=$?
(( rc == 0 )) || fail "replacement failed; file left unchanged"

exit 0
