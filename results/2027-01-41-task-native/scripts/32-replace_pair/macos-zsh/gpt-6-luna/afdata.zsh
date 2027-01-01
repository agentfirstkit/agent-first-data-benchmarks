#!/bin/zsh

# Replace OLD with NEW in ROOT/notice.txt only when exactly two
# non-overlapping literal matches are present.

if (( $# != 3 )); then
  print -u2 -r -- 'usage: solution.zsh ROOT OLD NEW'
  exit 2
fi

root=$1
old=$2
new=$3

if [[ -z $old ]]; then
  print -u2 -r -- 'OLD must be nonempty'
  exit 2
fi

# Newlines (including CRLF components) are not valid in either argument.
if [[ $old == *$'\n'* || $old == *$'\r'* || $new == *$'\n'* || $new == *$'\r'* ]]; then
  print -u2 -r -- 'OLD and NEW must be single-line strings'
  exit 2
fi

if [[ ! -d $root || -L $root ]]; then
  print -u2 -r -- 'ROOT must be an existing directory, not a symbolic link'
  exit 1
fi

if [[ $root == /* ]]; then
  file="$root/notice.txt"
else
  file="./$root/notice.txt"
fi
if [[ ! -f $file || -L $file ]]; then
  print -u2 -r -- 'ROOT/notice.txt must be an existing regular file, not a symbolic link'
  exit 1
fi

afdata text replace "$file" --old="$old" --new="$new" --count 2 || exit $?
