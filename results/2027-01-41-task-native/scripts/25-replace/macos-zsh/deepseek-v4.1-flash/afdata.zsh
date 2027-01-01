#!/bin/zsh

if (( $# != 3 )); then
  print -u2 -- "usage: solution.zsh ROOT OLD NEW"
  exit 2
fi

root=$1
old=$2
new=$3

if [[ -z "$root" || -z "$old" ]]; then
  print -u2 -- "ROOT and OLD must be nonempty"
  exit 2
fi

if [[ "$root" != /* ]]; then
  notes="./${root%/}/notes.txt"
else
  notes="${root%/}/notes.txt"
fi

if [[ ! -d "$root" || -L "$root" ]]; then
  print -u2 -- "ROOT is not a directory"
  exit 2
fi

if [[ ! -f "$notes" || -L "$notes" ]]; then
  print -u2 -- "notes.txt is not a regular file"
  exit 2
fi

if ! afdata text find "$notes" --text="$old" --count 1 >/dev/null; then
  exit 1
fi

if ! afdata text replace "$notes" --old="$old" --new="$new" --count 1; then
  exit 1
fi

exit 0
