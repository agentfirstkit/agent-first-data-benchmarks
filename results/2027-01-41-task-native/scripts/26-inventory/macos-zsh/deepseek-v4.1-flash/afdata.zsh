#!/bin/zsh
emulate -L zsh

if [[ $# -ne 1 || -z $1 ]]; then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 1
fi

root=$1
data_dir="$root/data"
out_file="$root/inventory.json"

# Validate the data directory and collect the sorted relative paths first.
# Nothing is written if this fails.
if ! inventory=$(afdata file list --recursive --suffix .txt --relative --raw -- "$data_dir"); then
  exit 1
fi

# Publish the resulting JSON array atomically through afdata.
if ! afdata file list --recursive --suffix .txt --relative \
    --output-file="$out_file" --replace -- "$data_dir" >/dev/null; then
  exit 1
fi

exit 0
