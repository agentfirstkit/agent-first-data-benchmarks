#!/bin/zsh -f

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root=$1

if [[ -z "$root" || ! -d "$root" ]]; then
  print -u2 -- "invalid root directory"
  exit 1
fi

notes_path="$root/notes"
index_path="$root/index.json"

if [[ ! -d "$notes_path" ]]; then
  print -u2 -- "notes directory is missing or invalid"
  exit 1
fi

if [[ -e "$index_path" && ! -f "$index_path" ]]; then
  print -u2 -- "index.json is not a regular file"
  exit 1
fi

# Keep relative paths beginning with '-' from being parsed as options.
list_path=$notes_path
out_path=$index_path
if [[ "$list_path" != /* && "$list_path" == -* ]]; then
  list_path="./$list_path"
fi
if [[ "$out_path" != /* && "$out_path" == -* ]]; then
  out_path="./$out_path"
fi

afdata file list "$list_path" \
  --suffix .md \
  --relative \
  --output-file "$out_path" \
  --replace >/dev/null
exit_code=$?
if (( exit_code != 0 )); then
  exit "$exit_code"
fi

exit 0
