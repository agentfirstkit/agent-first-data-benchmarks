#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Writes ROOT/index.json: a JSON array of the names of regular files directly
# inside ROOT/notes whose names end in ".md" (hidden names included), sorted by
# UTF-8 bytes. On any error, index.json is left unchanged.

emulate -L zsh
setopt null_glob no_unset
export LC_ALL=C

tmp=""
cleanup() {
  if [[ -n $tmp && -e $tmp ]]; then
    rm -f -- "$tmp"
  fi
  tmp=""
}
trap 'cleanup' EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM
trap 'cleanup; exit 129' HUP

fail() {
  print -u2 -r -- "error: $1"
  exit 1
}

if (( $# != 1 )); then
  fail "usage: solution.zsh ROOT"
fi

root=$1

[[ -n $root ]] || fail "ROOT is empty"
[[ -d $root ]] || fail "ROOT is not a directory"

notes=$root/notes
if [[ -L $notes || ! -d $notes ]]; then
  fail "notes/ is absent or not a directory"
fi

index=$root/index.json
if [[ -d $index && ! -L $index ]]; then
  fail "index.json is a directory"
fi

# Regular plain files only (the '.' qualifier excludes symlinks and other
# types), hidden names included (D), no match is not an error (N).
files=("$notes"/*.md(DN.))

# Sort by bytes (LC_ALL=C is set above).
sorted=("${(@o)files}")

out="["
sep=""
for name in "${sorted[@]}"; do
  base=${name:t}
  s=$base
  s=${s//\\/'\\'}
  s=${s//\"/'\"'}
  s=${s//$'\t'/'\t'}
  s=${s//$'\n'/'\n'}
  out+="$sep\"$s\""
  sep=","
done
out+="]"

tmp_out=$(mktemp "$root/.index.json.XXXXXX") || fail "cannot create temporary file in ROOT"
tmp=$tmp_out

if ! print -r -- "$out" >| "$tmp"; then
  fail "cannot write temporary file"
fi

if ! mv -f -- "$tmp" "$index"; then
  fail "cannot replace index.json"
fi
tmp=""
exit 0
