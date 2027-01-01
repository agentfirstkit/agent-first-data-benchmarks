#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Copies each file named in ROOT/list.txt from ROOT/src/ to ROOT/out/.
# Validates everything before copying; never overwrites existing targets.
export LC_ALL=C

die() {
  printf '%s\n' "error: $*" >&2
  exit 1
}

if [ "$#" -lt 1 ]; then
  printf '%s\n' "usage: $0 ROOT [ARGS...]" >&2
  exit 2
fi

root=$1
[ -d "$root" ] && [ ! -L "$root" ] || die "ROOT is not a directory: $root"

list=$root/list.txt
src=$root/src
out=$root/out

[ -f "$list" ] && [ ! -L "$list" ] || die "missing or non-regular list.txt"
[ -d "$src" ] && [ ! -L "$src" ] || die "missing or non-directory src/"
[ -d "$out" ] && [ ! -L "$out" ] || die "missing or non-directory out/"

# list.txt must be valid UTF-8 and contain no NUL bytes.
iconv -f UTF-8 -t UTF-8 < "$list" >/dev/null 2>&1 || die "list.txt is not valid UTF-8"
nul=$(tr -cd '\000' < "$list" | wc -c)
[ $? -eq 0 ] || die "cannot read list.txt"
nul=${nul//[!0-9]/}
[ "$nul" = 0 ] || die "list.txt contains NUL bytes"

# Parse names (LF or CRLF, unterminated last line allowed).
names=()
declare -A seen=()
while IFS= read -r line || [ -n "$line" ]; do
  line=${line%$'\r'}
  [ -n "$line" ] || continue
  case $line in
    .|..) die "invalid name: $line" ;;
    */*|*\\*) die "name contains slash or backslash: $line" ;;
  esac
  if [ -n "${seen[$line]+x}" ]; then
    die "duplicate name: $line"
  fi
  seen[$line]=1
  names+=("$line")
done < "$list"

# Validate all inputs and targets before changing anything.
for name in "${names[@]}"; do
  s=$src/$name
  d=$out/$name
  [ -f "$s" ] && [ ! -L "$s" ] || die "missing or non-regular source: $name"
  if [ -e "$d" ] || [ -L "$d" ]; then
    die "target already exists: $name"
  fi
done

# Copy. On failure, remove only the files this run created.
created=()
for name in "${names[@]}"; do
  d=$out/$name
  created+=("$d")
  if ! cp -- "$src/$name" "$d"; then
    for c in "${created[@]}"; do
      rm -f -- "$c"
    done
    die "copy failed: $name"
  fi
done

exit 0
