#!/bin/zsh
# Usage: /bin/zsh -f solution.zsh ROOT
# Creates ROOT/bundle.bin = bytes of ROOT/first.bin followed by ROOT/second.bin.
emulate -L zsh
setopt noclobber no_unset

typeset -i created=0
typeset root dst src1 src2 f

fail() {
  print -u2 -- "error: $1"
  exit 1
}

cleanup_partial() {
  if (( created )); then
    rm -f -- "$dst"
    created=0
  fi
}
trap 'cleanup_partial; exit 130' INT TERM HUP

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root=$1
[[ -n $root ]] || fail "ROOT is empty"

# Make relative paths safe for commands (no leading dash ambiguity).
if [[ $root != /* ]]; then
  root="./$root"
fi

[[ -L $root ]] && fail "ROOT is a symbolic link"
[[ -d $root ]] || fail "ROOT is not a directory"

src1=$root/first.bin
src2=$root/second.bin
dst=$root/bundle.bin

for f in "$src1" "$src2"; do
  [[ -L $f ]] && fail "input is a symbolic link: $f"
  [[ -f $f ]] || fail "input is not a regular file: $f"
  [[ -r $f ]] || fail "input is not readable: $f"
done

[[ -e $dst || -L $dst ]] && fail "destination already exists: $dst"

created=1
if ! cat "$src1" "$src2" > "$dst"; then
  cleanup_partial
  fail "concatenation failed"
fi
created=0

exit 0
