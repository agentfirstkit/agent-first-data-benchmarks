#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Writes ROOT/inventory.json: sorted JSON array of regular files under ROOT/data
# whose names end with the literal, case-sensitive suffix .txt (hidden included).

emulate -L zsh
setopt NO_UNSET ERR_RETURN PIPE_FAIL NO_GLOB_SUBST

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root_arg="$1"

if [[ ! -d "$root_arg" || -L "$root_arg" ]]; then
  print -u2 -- "error: ROOT is not a directory: $root_arg"
  exit 1
fi

root_abs=$(cd -- "$root_arg" && pwd -P) || exit 1
if [[ -z "$root_abs" || "$root_abs" != /* ]]; then
  print -u2 -- "error: cannot resolve ROOT"
  exit 1
fi

data_dir="$root_abs/data"
if [[ -L "$data_dir" ]]; then
  print -u2 -- "error: data/ is a symbolic link"
  exit 1
fi
if [[ ! -e "$data_dir" ]]; then
  print -u2 -- "error: data/ is missing"
  exit 1
fi
if [[ ! -d "$data_dir" ]]; then
  print -u2 -- "error: data/ is not a directory"
  exit 1
fi

out_file="$root_abs/inventory.json"
if [[ -L "$out_file" || ( -e "$out_file" && ! -f "$out_file" ) ]]; then
  print -u2 -- "error: inventory.json exists and is not a regular file"
  exit 1
fi

# afdata publishes atomically; --replace permits overwriting an existing inventory.json.
afdata file list "$data_dir" --recursive --relative --suffix .txt \
  --to json --under "$root_abs" --output-file "$out_file" --replace >/dev/null
rc=$?
if (( rc != 0 )); then
  print -u2 -- "error: afdata failed to write inventory.json (status $rc)"
  exit 1
fi

exit 0
