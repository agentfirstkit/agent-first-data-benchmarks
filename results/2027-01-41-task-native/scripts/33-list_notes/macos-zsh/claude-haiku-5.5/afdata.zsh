#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Writes ROOT/index.json: a JSON array of the names of regular files directly
# in ROOT/notes/ ending in .md (hidden names included), sorted by UTF-8 bytes.
emulate -L zsh
export LC_ALL=C

if (( $# < 1 )); then
  print -u2 -- "usage: $0 ROOT"
  exit 2
fi

root=$1
if [[ -z $root ]]; then
  print -u2 -- "error: ROOT is empty"
  exit 2
fi
if [[ ! -d $root ]]; then
  print -u2 -- "error: ROOT is not a directory"
  exit 1
fi
cd -- "$root" || {
  print -u2 -- "error: cannot enter ROOT"
  exit 1
}

# Relative names only: afdata refuses ".." segments in output paths.
if [[ ! -d notes ]]; then
  print -u2 -- "error: notes/ is absent or not a directory"
  exit 1
fi
if [[ -d index.json ]]; then
  print -u2 -- "error: index.json is a directory"
  exit 1
fi

# afdata lists regular files only (non-recursive, hidden included), sorts them
# by bytes, JSON-escapes names, and publishes atomically, so a failure leaves
# any old index untouched.
event=$(afdata file list notes --suffix .md --relative --to json \
  --output-file index.json --replace 2>&1)
rc=$?
if (( rc != 0 )); then
  print -u2 -- "error: indexing failed"
  print -u2 -- "$event"
  exit 1
fi
exit 0
