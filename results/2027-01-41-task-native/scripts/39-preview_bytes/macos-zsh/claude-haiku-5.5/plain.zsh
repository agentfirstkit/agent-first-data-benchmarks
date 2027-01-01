#!/bin/zsh -f
# Usage: solution.zsh ROOT
# Creates ROOT/preview.bin from the first 17 bytes of ROOT/input.bin.
# Refuses a missing input or an existing destination. Exits nonzero
# without changing anything on invalid input.

fail() {
  print -u2 -- "solution.zsh: $1"
  exit 1
}

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root=$1
src=$root/input.bin
dst=$root/preview.bin

# ROOT must be a real directory (not a link).
[[ -L $root ]] && fail "ROOT is a link: $root"
[[ -d $root ]] || fail "ROOT is not a directory: $root"

# Input must be a readable regular file (not a link).
[[ -L $src ]] && fail "input is a link: $src"
[[ -f $src ]] || fail "input is missing or not a regular file: $src"
[[ -r $src ]] || fail "input is not readable: $src"

# Destination must not exist in any form.
if [[ -e $dst || -L $dst ]]; then
  fail "destination already exists: $dst"
fi

# Create the destination exclusively (noclobber); fails if it appeared meanwhile.
if ! ( set -C; : > "$dst" ) 2>/dev/null; then
  fail "cannot create destination: $dst"
fi

# Copy the first 17 bytes (or fewer) into our own newly created file.
if ! head -c 17 -- "$src" >| "$dst" 2>/dev/null; then
  rm -f -- "$dst"
  fail "failed to write destination: $dst"
fi

exit 0
