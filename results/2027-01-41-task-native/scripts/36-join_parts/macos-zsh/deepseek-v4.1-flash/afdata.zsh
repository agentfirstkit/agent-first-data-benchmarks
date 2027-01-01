#!/bin/zsh -f

emulate -L zsh
setopt no_unset

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 1
fi

arg_root=$1
if [[ -z $arg_root ]]; then
  print -u2 -- "invalid ROOT"
  exit 1
fi

root=$arg_root
while [[ $root != / && $root == */ ]]; do
  root=${root%/}
done
if [[ $root != /* ]]; then
  root="./$root"
fi

first="$root/first.bin"
second="$root/second.bin"
dest="$root/bundle.bin"

# Validate the root and both inputs before creating or changing anything.
if [[ ! -d $root || -L $root ]]; then
  print -u2 -- "invalid ROOT directory"
  exit 1
fi

if ! afdata file list "$root" --name first.bin --require-count 1 >/dev/null 2>&1; then
  print -u2 -- "first.bin is missing or is not a regular file"
  exit 1
fi

if ! afdata file list "$root" --name second.bin --require-count 1 >/dev/null 2>&1; then
  print -u2 -- "second.bin is missing or is not a regular file"
  exit 1
fi

if [[ -e $dest || -L $dest ]]; then
  print -u2 -- "destination already exists"
  exit 1
fi

if [[ ! -r $first || ! -r $second ]]; then
  print -u2 -- "input file is not readable"
  exit 1
fi

tmp=""
cleanup() {
  if [[ -n ${tmp:-} && ( -e $tmp || -L $tmp ) ]]; then
    afdata file remove "$tmp" --under "$root" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp "$root/.bundle.tmp.XXXXXX") || {
  print -u2 -- "cannot create temporary file"
  exit 1
}

cat -- "$first" "$second" > "$tmp"
cat_status=$?
if (( cat_status != 0 )); then
  print -u2 -- "cannot concatenate input files"
  exit 1
fi

if ! afdata file rename "$tmp" "$dest" --under "$root" >/dev/null 2>&1; then
  print -u2 -- "cannot create bundle.bin"
  exit 1
fi
tmp=""

exit 0
