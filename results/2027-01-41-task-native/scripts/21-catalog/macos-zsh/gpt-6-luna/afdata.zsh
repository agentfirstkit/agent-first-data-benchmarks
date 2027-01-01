#!/bin/zsh

# Publish ROOT/catalog.json from regular .svg files under ROOT/drawings.
# afdata supplies the recursive, hidden-file-inclusive, JSON-safe sorted listing
# and publishes it atomically.

if (( $# != 1 )); then
  print -u2 -- 'usage: solution.zsh ROOT'
  exit 2
fi

root=$1
if [[ -z $root ]]; then
  print -u2 -- 'ROOT must be an existing directory'
  exit 1
fi
case $root in
  /*) ;;
  *) root="./$root" ;;
esac
if [[ ! -d $root || -L $root ]]; then
  print -u2 -- 'ROOT must be an existing directory'
  exit 1
fi

drawings="$root/drawings"
if [[ ! -d $drawings || -L $drawings ]]; then
  print -u2 -- 'ROOT/drawings must be an existing directory'
  exit 1
fi

report="$root/catalog.json"
if [[ -L $report || ( -e $report && ! -f $report ) ]]; then
  print -u2 -- 'ROOT/catalog.json must be absent or a regular file'
  exit 1
fi

if ! afdata file list "$drawings" \
  --relative --suffix .svg --recursive --to json \
  --output-file "$report" --replace; then
  print -u2 -- 'could not publish ROOT/catalog.json'
  exit 1
fi

exit 0
