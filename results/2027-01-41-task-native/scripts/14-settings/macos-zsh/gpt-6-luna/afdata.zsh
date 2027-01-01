#!/bin/zsh
emulate -L zsh
setopt errexit nounset

if (( $# != 1 )); then
  print -u2 -r -- 'usage: solution.zsh ROOT'
  exit 2
fi

root=$1
if [[ ! -d "$root" ]]; then
  print -u2 -r -- 'ROOT must be a directory'
  exit 1
fi

file="$root/settings.json"
if [[ ! -f "$file" ]]; then
  print -u2 -r -- 'ROOT/settings.json must be a regular file'
  exit 1
fi

# afdata validates the complete JSON document and the existing value's type
# before replacing just that scalar, preserving all surrounding bytes.
afdata set "$file" /sync/enabled --json true --require-existing --require-type boolean
