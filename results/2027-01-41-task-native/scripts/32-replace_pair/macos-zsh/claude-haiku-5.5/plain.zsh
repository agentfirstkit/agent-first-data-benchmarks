#!/bin/zsh -f
# Usage: solution.zsh ROOT OLD NEW
# Replaces OLD with NEW in ROOT/notice.txt only when OLD occurs exactly
# twice, non-overlapping, counted left to right. All matching is literal.
emulate -L zsh
setopt no_unset

fail() {
  print -ru2 -- "error: $1"
  exit 1
}

(( $# == 3 )) || fail "expected exactly 3 arguments: ROOT OLD NEW"

root=$1
old=$2
new=$3

[[ -n $old ]] || fail "OLD must be nonempty"
[[ -d $root && ! -L $root ]] || fail "ROOT is not a directory: $root"

file="$root/notice.txt"
[[ -f $file && ! -L $file ]] || fail "missing or non-regular file: $file"
[[ -r $file && -w $file ]] || fail "file is not readable and writable: $file"

# Read the whole file as raw bytes: no IFS trimming, no backslash escapes,
# and the trailing newline (or its absence) is preserved. read returns
# nonzero at EOF because no NUL delimiter exists, which is expected.
content=""
IFS= read -r -d '' content < "$file"
if [[ ! -r $file ]]; then
  fail "cannot read: $file"
fi

# Collect matches left to right, stopping once a third match is seen.
count=0
out=""
rest=$content
while [[ $rest == *"$old"* ]]; do
  count=$(( count + 1 ))
  (( count > 2 )) && break
  pre=${rest%%"$old"*}
  out+=$pre$new
  rest=${rest#"$pre$old"}
done

(( count == 2 )) || fail "expected exactly 2 matches, found $count"

out+=$rest
printf '%s' "$out" >| "$file" || fail "write failed: $file"
exit 0
