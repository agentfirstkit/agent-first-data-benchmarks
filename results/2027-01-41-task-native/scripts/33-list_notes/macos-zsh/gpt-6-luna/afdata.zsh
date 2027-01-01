#!/bin/zsh

# Build ROOT/index.json from regular Markdown files directly in ROOT/notes.

if (( $# != 1 )); then
  print -u2 -- 'usage: solution.zsh ROOT'
  exit 2
fi

root=$1
if [[ -z "$root" ]]; then
  print -u2 -- 'ROOT must not be empty'
  exit 2
fi

if [[ ! -d "$root" || -L "$root" ]]; then
  print -u2 -- 'ROOT must be a directory'
  exit 1
fi

notes="$root/notes"
if [[ ! -d "$notes" || -L "$notes" ]]; then
  print -u2 -- 'ROOT/notes must be a directory'
  exit 1
fi

index="$root/index.json"
if [[ -e "$index" || -L "$index" ]]; then
  if [[ ! -f "$index" || -L "$index" ]]; then
    print -u2 -- 'ROOT/index.json must be absent or a regular file'
    exit 1
  fi
fi

if ! afdata file list "$notes" --relative --suffix .md --to json --output-file "$index" --replace; then
  print -u2 -- 'failed to write ROOT/index.json'
  exit 1
fi

exit 0
