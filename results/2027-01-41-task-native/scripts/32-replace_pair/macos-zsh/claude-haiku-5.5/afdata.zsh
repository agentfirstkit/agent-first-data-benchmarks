#!/bin/zsh -f
# Usage: solution.zsh ROOT OLD NEW
# Replace OLD with NEW in ROOT/notice.txt only when OLD occurs exactly twice
# (non-overlapping, left to right). All matching is literal.

emulate -L zsh
setopt err_return no_unset

fail() {
  print -u2 -- "error: $1"
  exit "${2:-1}"
}

if (( $# != 3 )); then
  print -u2 -- "usage: solution.zsh ROOT OLD NEW"
  exit 2
fi

root=$1
old=$2
new=$3

# Validate the arguments before touching any file.
[[ -n $old ]] || fail "OLD must be nonempty"
if [[ $old == *$'\n'* || $old == *$'\r'* ]]; then
  fail "OLD must be a single line"
fi
if [[ $new == *$'\n'* || $new == *$'\r'* ]]; then
  fail "NEW must be a single line"
fi

[[ -d $root ]] || fail "ROOT is not a directory: $root"
[[ ! -L $root ]] || fail "ROOT must not be a link: $root"

target=$root/notice.txt
[[ -e $target || -L $target ]] || fail "missing file: $target"
[[ ! -L $target ]] || fail "file must not be a link: $target"
[[ -f $target ]] || fail "not a regular file: $target"
[[ -r $target && -w $target ]] || fail "file is not readable and writable: $target"

# Preflight: count the literal non-overlapping matches.
found=$(afdata text find "$target" --text="$old" --count 2)
rc=$?
(( rc == 0 )) || fail "match count is not exactly 2 (or file unreadable)" 1
case $found in
  *'"code":"text_found"'*) ;;
  *) fail "unexpected text find result" 1 ;;
esac

# Replace exactly two matches; afdata checks the count and stages the change.
done_out=$(afdata text replace "$target" --old="$old" --new="$new" --count 2)
rc=$?
(( rc == 0 )) || fail "replacement failed; file left unchanged" 1
case $done_out in
  *'"code":"text_replaced"'*) ;;
  *) fail "unexpected text replace result" 1 ;;
esac

exit 0
