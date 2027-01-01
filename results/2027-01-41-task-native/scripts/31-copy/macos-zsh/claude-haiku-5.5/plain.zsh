#!/bin/zsh
# Usage: /bin/zsh -f solution.zsh ROOT
# Copies each file named in ROOT/list.txt from ROOT/src/ to ROOT/out/.
# Validates everything before changing anything; exit 0 on success.

setopt NO_CLOBBER

die() {
  print -r -u2 -- "error: $*"
  exit 1
}

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root=$1
[[ -n $root ]] || die "ROOT is empty"
[[ -d $root ]] || die "ROOT is not a directory: $root"
[[ ! -L $root ]] || die "ROOT is a symbolic link: $root"

listf=$root/list.txt
src=$root/src
out=$root/out

[[ -e $listf || -L $listf ]] || die "missing list.txt"
[[ -f $listf && ! -L $listf ]] || die "list.txt is not a regular file"
[[ -d $src && ! -L $src ]] || die "src/ is missing or not a directory"
[[ -d $out && ! -L $out ]] || die "out/ is missing or not a directory"

# list.txt must be valid UTF-8 without NUL bytes.
iconv -f UTF-8 -t UTF-8 < "$listf" > /dev/null 2>&1 || die "list.txt is not valid UTF-8"
if ! tr -d '\000' < "$listf" | cmp -s - "$listf"; then
  die "list.txt contains NUL bytes"
fi

names=()
typeset -A seen
while true; do
  line=
  if ! IFS= read -r line; then
    [[ -n $line ]] || break
  fi
  line=${line%$'\r'}
  [[ -n $line ]] || continue

  [[ $line != "." && $line != ".." ]] || die "invalid name: $line"
  [[ $line != */* ]] || die "name contains a slash: $line"
  [[ $line != *\\* ]] || die "name contains a backslash: $line"
  [[ -z ${seen[$line]} ]] || die "duplicate name: $line"
  seen[$line]=1
  names+=("$line")
done < "$listf"

# Validate every entry before changing anything.
for name in "${names[@]}"; do
  s=$src/$name
  d=$out/$name
  [[ -f $s && ! -L $s ]] || die "missing or non-regular input: $name"
  [[ ! -e $d && ! -L $d ]] || die "target already exists: $name"
done

created=()
for name in "${names[@]}"; do
  created+=("$out/$name")
  if ! cat -- "$src/$name" > "$out/$name"; then
    rm -f -- "${created[@]}"
    die "copy failed: $name"
  fi
done

exit 0
