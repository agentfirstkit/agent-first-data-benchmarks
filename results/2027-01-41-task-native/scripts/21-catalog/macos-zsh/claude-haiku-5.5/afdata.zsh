#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Publishes ROOT/catalog.json: a sorted JSON array of the paths (relative to
# ROOT/drawings, joined with "/") of every regular file ending in ".svg"
# under ROOT/drawings, including hidden files and directories.
# On any invalid input the script exits nonzero and changes nothing.

set -u

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root=$1
if [[ -z $root ]]; then
  print -u2 -- "ROOT must not be empty"
  exit 2
fi
# Keep a leading dash from being read as an option by afdata.
if [[ $root == -* ]]; then
  root=./$root
fi

# ROOT must be a real directory (not a link).
if [[ -L $root || ! -d $root ]]; then
  print -u2 -- "ROOT is not a directory: $1"
  exit 1
fi

drawings=$root/drawings
if [[ -L $drawings || ! -d $drawings ]]; then
  print -u2 -- "missing drawings directory under ROOT: $1"
  exit 1
fi

target=$root/catalog.json
if [[ -L $target ]]; then
  print -u2 -- "catalog.json must not be a link"
  exit 1
fi
if [[ -e $target && ! -f $target ]]; then
  print -u2 -- "catalog.json exists and is not a regular file"
  exit 1
fi

# afdata lists regular files (hidden included) recursively, sorts them by
# code point, emits a JSON array of relative "/" paths, and publishes
# atomically, so a failure leaves any previous catalog.json intact.
out=$(afdata file list "$drawings" --relative --recursive --suffix .svg \
  --to json --under "$root" --output-file "$target" --replace)
rc=$?
if (( rc != 0 )); then
  print -u2 -- "failed to publish catalog.json"
  exit 1
fi
if [[ $out != *'"code":"published"'* ]]; then
  print -u2 -- "unexpected afdata result"
  exit 1
fi

exit 0
