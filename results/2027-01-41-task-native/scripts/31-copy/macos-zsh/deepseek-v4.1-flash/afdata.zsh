#!/bin/zsh -f

fail() {
  print -u2 -r -- "error: $1"
  exit 1
}

if (( $# != 1 )); then
  fail "expected exactly one ROOT argument"
fi

root=$1
if [[ -z "$root" ]]; then
  fail "ROOT must not be empty"
fi

# Remove trailing slashes while keeping the root slash itself.
while [[ "$root" != "/" && "$root" == */ ]]; do
  root=${root%/}
done

case "$root" in
  /*) base="$root" ;;
  *)  base="./$root" ;;
esac

if [[ -L "$base" || ! -d "$base" ]]; then
  fail "ROOT is not a directory, or is a symbolic link"
fi

listfile="$base/list.txt"
srcdir="$base/src"
outdir="$base/out"

if [[ -L "$listfile" || ! -f "$listfile" ]]; then
  fail "list.txt is missing, not regular, or is a symbolic link"
fi
if [[ -L "$srcdir" || ! -d "$srcdir" ]]; then
  fail "src is missing, not a directory, or is a symbolic link"
fi
if [[ -L "$outdir" || ! -d "$outdir" ]]; then
  fail "out is missing, not a directory, or is a symbolic link"
fi

if ! list_content=$(afdata text lines "$listfile" --raw); then
  fail "could not read UTF-8 list.txt"
fi

typeset -a names
names=()
if [[ -n "$list_content" ]]; then
  names=("${(@f)list_content}")
fi

typeset -a leaves
leaves=()
typeset -A seen
seen=()

for name in "${names[@]}"; do
  [[ -z "$name" ]] && continue

  case "$name" in
    "."|"..")
      fail "invalid filename in list: $name"
      ;;
    */*|*\\*)
      fail "invalid filename in list: $name"
      ;;
  esac

  if (( ${+seen[$name]} )); then
    fail "duplicate filename in list: $name"
  fi
  seen[$name]=1
  leaves+=("$name")
done

# Validate every source and target before making any changes.
for name in "${leaves[@]}"; do
  source_path="$srcdir/$name"
  target_path="$outdir/$name"

  if [[ -L "$source_path" || ! -f "$source_path" ]]; then
    fail "source is missing, not a regular file, or is a symbolic link: $name"
  fi
  if [[ -e "$target_path" || -L "$target_path" ]]; then
    fail "target already exists: $name"
  fi
done

for name in "${leaves[@]}"; do
  source_path="$srcdir/$name"
  target_path="$outdir/$name"

  if ! afdata file copy "$source_path" "$target_path" --under "$base" --verify-content >/dev/null; then
    fail "failed to copy: $name"
  fi
done

exit 0
