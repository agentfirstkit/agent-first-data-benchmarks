#!/bin/zsh -f

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 64
fi

root=$1
if [[ -z $root ]]; then
  print -u2 -- "invalid ROOT: empty path"
  exit 1
fi

while [[ $root == */ && $root != / ]]; do
  root=${root%/}
done

if [[ $root == / ]]; then
  drawings=/drawings
  catalog=/catalog.json
else
  drawings="${root}/drawings"
  catalog="${root}/catalog.json"
fi

if [[ ! -d $root ]]; then
  print -u2 -- "ROOT is not a directory"
  exit 1
fi
if [[ ! -d $drawings ]]; then
  print -u2 -- "drawings is not a directory"
  exit 1
fi
if [[ -e $catalog && ! -f $catalog ]] || [[ -L $catalog ]]; then
  print -u2 -- "catalog.json is not a regular file"
  exit 1
fi

afdata file list \
  --recursive \
  --suffix .svg \
  --relative \
  --to json \
  --output-file="$catalog" \
  --replace \
  -- "$drawings" >/dev/null
rc=$?
if (( rc != 0 )); then
  exit "$rc"
fi

exit 0
