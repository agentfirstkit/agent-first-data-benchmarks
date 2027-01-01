#!/bin/zsh -f
setopt NO_UNSET

if (( $# != 3 )); then
  print -u2 -r -- "usage: solution.zsh ROOT OLD NEW"
  exit 2
fi

root=$1
old=$2
new=$3

if [[ -z $old ]]; then
  print -u2 -r -- "OLD must be nonempty"
  exit 2
fi

if [[ -n $root ]]; then
  while [[ $root == */ && $root != "/" ]]; do
    root=${root%/}
  done
fi

if [[ -z $root || ! -d $root || -L $root ]]; then
  print -u2 -r -- "ROOT must be an existing directory without a symlink"
  exit 2
fi

if [[ $root != /* ]]; then
  root="./$root"
fi

message="${root%/}/message.txt"

if [[ ! -f $message || -L $message ]]; then
  print -u2 -r -- "message.txt must be a regular file without a symlink"
  exit 2
fi

afdata text replace "$message" \
  --old="$old" \
  --new="$new" \
  --count 1 \
  --max-input-bytes 1073741824 \
  --max-output-bytes 1073741824
rc=$?
if (( rc != 0 )); then
  exit $rc
fi
exit 0
