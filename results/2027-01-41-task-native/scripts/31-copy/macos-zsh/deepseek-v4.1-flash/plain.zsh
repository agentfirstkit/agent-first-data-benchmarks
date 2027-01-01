#!/bin/zsh -f

fail() {
  print -r -- "error: $1" >&2
  exit 1
}

if (( $# != 1 )); then
  print -r -- "usage: solution.zsh ROOT" >&2
  exit 1
fi

root="$1"

# Remove trailing slashes (except for the root directory itself) so that
# symlink checks inspect the directory entry named by ROOT.
while [[ "$root" == */ && "$root" != "/" ]]; do
  root="${root%/}"
done

if [[ -z "$root" || ! -d "$root" || -L "$root" ]]; then
  fail "ROOT is not an existing non-symlink directory"
fi

case "$root" in
  /*) prefix="$root" ;;
  *)  prefix="./$root" ;;
esac

list="$prefix/list.txt"
srcdir="$prefix/src"
outdir="$prefix/out"

if [[ ! -f "$list" || -L "$list" || ! -r "$list" ]]; then
  fail "list.txt is not a readable regular file"
fi
if ! iconv -f UTF-8 -t UTF-8 "$list" >/dev/null 2>&1; then
  fail "list.txt is not valid UTF-8"
fi
if [[ ! -d "$srcdir" || -L "$srcdir" ]]; then
  fail "src is not an existing non-symlink directory"
fi
if [[ ! -d "$outdir" || -L "$outdir" ]]; then
  fail "out is not an existing non-symlink directory"
fi

typeset -a names
typeset -a copied

add_name() {
  local name="$1"
  local old

  if [[ -z "$name" ]]; then
    return 0
  fi

  if [[ "$name" == *$'\0'* ]]; then
    fail "filename contains a NUL byte"
  fi
  if [[ "$name" == "." || "$name" == ".." ]]; then
    fail "invalid filename: $name"
  fi
  if [[ "$name" == */* || "$name" == *'\'* ]]; then
    fail "filename contains a path separator: $name"
  fi

  for old in "${names[@]}"; do
    if [[ "$old" == "$name" ]]; then
      fail "duplicate filename: $name"
    fi
  done

  names+=("$name")
}

line=""
while true; do
  if IFS= read -r line; then
    add_name "${line%$'\r'}"
  else
    if [[ -n "$line" ]]; then
      add_name "${line%$'\r'}"
    fi
    break
  fi
done < "$list"

# Validate every source and target before creating or changing any file.
for name in "${names[@]}"; do
  src="$srcdir/$name"
  dst="$outdir/$name"

  if [[ -L "$src" || ! -f "$src" || ! -r "$src" ]]; then
    fail "missing or non-regular source file: $name"
  fi
  if [[ -L "$dst" || -e "$dst" ]]; then
    fail "target already exists: $name"
  fi
done

for name in "${names[@]}"; do
  src="$srcdir/$name"
  dst="$outdir/$name"

  if ! cp "$src" "$dst"; then
    rm -f "$dst" >/dev/null 2>&1
    for old in "${copied[@]}"; do
      rm -f "$outdir/$old" >/dev/null 2>&1
    done
    fail "failed to copy: $name"
  fi
  copied+=("$name")
done

exit 0
