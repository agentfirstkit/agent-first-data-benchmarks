#!/bin/zsh

# Concatenate ROOT/first.bin and ROOT/second.bin into ROOT/bundle.bin.

if (( $# != 1 )); then
  print -u2 -- "Usage: $0 ROOT"
  exit 2
fi

root=$1
if [[ -z $root || ! -d $root || -L $root ]]; then
  print -u2 -- "Invalid ROOT: expected a directory"
  exit 1
fi

# Prefix relative paths so names beginning with '-' are never parsed as options.
if [[ $root == /* ]]; then
  root_path=$root
else
  root_path=./$root
fi

first=$root_path/first.bin
second=$root_path/second.bin
dest=$root_path/bundle.bin

if [[ ! -f $first || -L $first || ! -r $first ]]; then
  print -u2 -- "Invalid input: first.bin must be a readable regular file"
  exit 1
fi
if [[ ! -f $second || -L $second || ! -r $second ]]; then
  print -u2 -- "Invalid input: second.bin must be a readable regular file"
  exit 1
fi
if [[ -e $dest || -L $dest ]]; then
  print -u2 -- "Refusing to replace existing bundle.bin"
  exit 1
fi

# noclobber is an additional safeguard against replacing a file.
setopt NO_CLOBBER
if command cat "$first" "$second" > "$dest"; then
  exit 0
else
  result=$?
  if command rm -f "$dest"; then
    :
  else
    print -u2 -- "Failed to remove incomplete bundle.bin"
  fi
  exit $result
fi
