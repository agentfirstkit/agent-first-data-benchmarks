#!/bin/zsh

# Build ROOT/inventory.json from regular .txt files beneath ROOT/data.

if (( $# != 1 )); then
  print -u2 -- 'usage: solution.zsh ROOT'
  exit 2
fi

root=$1
if [[ -z "$root" || ! -d "$root" || -L "$root" ]]; then
  print -u2 -- 'ROOT must be an existing directory'
  exit 2
fi

data="$root/data"
if [[ ! -d "$data" || -L "$data" ]]; then
  print -u2 -- 'ROOT/data must be an existing directory'
  exit 2
fi

inventory="$root/inventory.json"
if [[ -L "$inventory" ]]; then
  print -u2 -- 'ROOT/inventory.json must not be a symbolic link'
  exit 2
fi
if [[ -e "$inventory" && ! -f "$inventory" ]]; then
  print -u2 -- 'ROOT/inventory.json must be a regular file'
  exit 2
fi

# Prefix relative input paths so a ROOT beginning with '-' stays positional.
data_arg=$data
if [[ "$data_arg" != /* ]]; then
  data_arg="./$data_arg"
fi

# afdata returns a UTF-8 JSON array, using slash-separated relative paths;
# it includes hidden names, recurses, filters by a literal suffix, and sorts.
if afdata file list "$data_arg" --recursive --relative --suffix .txt \
  "--output-file=$inventory" --replace; then
  exit 0
else
  rc=$?
  exit "$rc"
fi
