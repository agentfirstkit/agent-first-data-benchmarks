#!/bin/zsh

# Replace exactly one literal occurrence in ROOT/message.txt.
if (( $# != 3 )); then
  print -u2 -- 'usage: solution.zsh ROOT OLD NEW'
  exit 2
fi

root=$1
old=$2
new=$3

if [[ -z $root ]]; then
  print -u2 -- 'ROOT must be a directory path'
  exit 2
fi
if [[ -z $old ]]; then
  print -u2 -- 'OLD must be nonempty'
  exit 2
fi
while [[ $root != / && $root == */ ]]; do
  root=${root%/}
done
if [[ ! -d $root || -L $root ]]; then
  print -u2 -- 'ROOT must be a directory and not a symbolic link'
  exit 2
fi

file="$root/message.txt"
# Keep relative paths beginning with '-' from being parsed as afdata options.
if [[ $file == -* ]]; then
  file="./$file"
fi
if [[ ! -f $file || -L $file ]]; then
  print -u2 -- 'ROOT/message.txt must be a regular file and not a symbolic link'
  exit 2
fi

# afdata validates UTF-8 and stages the edit; --count also rejects zero or
# multiple non-overlapping literal matches without publishing a change.
afdata text replace "$file" \
  --old="$old" \
  --new="$new" \
  --count 1 \
  --max-input-bytes 9007199254740991 \
  --max-output-bytes 9007199254740991
afdata_rc=$?
if (( afdata_rc != 0 )); then
  exit "$afdata_rc"
fi
exit 0
