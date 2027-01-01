#!/bin/zsh -f

setopt NOCLOBBER

fail() {
  print -u2 -- "solution.zsh: $1"
  exit 1
}

if (( $# != 1 )); then
  fail "expected exactly one argument: ROOT"
fi

root=$1

if [[ -z "$root" || -L "$root" || ! -d "$root" ]]; then
  fail "ROOT must be an existing directory"
fi

if [[ ! -x "$root" || ! -w "$root" ]]; then
  fail "ROOT must be searchable and writable"
fi

if [[ "$root" == /* ]]; then
  if [[ "$root" == */ ]]; then
    base=$root
  else
    base="$root/"
  fi
else
  if [[ "$root" == */ ]]; then
    base="./$root"
  else
    base="./$root/"
  fi
fi

first="${base}first.bin"
second="${base}second.bin"
dest="${base}bundle.bin"

if [[ -L "$first" || ! -e "$first" || ! -f "$first" || ! -r "$first" ]]; then
  fail "first.bin must be a readable regular file"
fi

if [[ -L "$second" || ! -e "$second" || ! -f "$second" || ! -r "$second" ]]; then
  fail "second.bin must be a readable regular file"
fi

if [[ -e "$dest" || -L "$dest" ]]; then
  fail "bundle.bin already exists"
fi

cat "$first" "$second" > "$dest"
cat_status=$?
if (( cat_status != 0 )); then
  if [[ -e "$dest" || -L "$dest" ]]; then
    if ! rm -f "$dest"; then
      print -u2 -- "solution.zsh: failed to remove incomplete bundle.bin"
    fi
  fi
  exit 1
fi

exit 0
