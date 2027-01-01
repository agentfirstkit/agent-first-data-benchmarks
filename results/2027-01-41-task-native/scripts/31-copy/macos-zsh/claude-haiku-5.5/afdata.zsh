#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Copies each regular file named in ROOT/list.txt from ROOT/src to ROOT/out.
# All input is validated before any file is created. On a copy failure,
# files created by this run are removed again.

emulate -L zsh
setopt err_return no_unset

die() {
  print -r -u2 -- "error: $*"
  exit 1
}

(( $# == 1 )) || die "usage: solution.zsh ROOT"

root_arg=$1
[[ -n $root_arg ]] || die "ROOT is empty"
[[ ! -L $root_arg ]] || die "ROOT is a symbolic link"
[[ -d $root_arg ]] || die "ROOT is not an existing directory"

root=$(cd -P -- "$root_arg" && pwd -P) || die "cannot resolve ROOT"
[[ -n $root ]] || die "cannot resolve ROOT"

list=$root/list.txt
src_dir=$root/src
out_dir=$root/out

[[ -f $list && ! -L $list ]] || die "list.txt is missing or not a regular file"
[[ -d $src_dir && ! -L $src_dir ]] || die "src/ is missing or not a directory"
[[ -d $out_dir && ! -L $out_dir ]] || die "out/ is missing or not a directory"

command -v afdata >/dev/null 2>&1 || die "afdata is not available"

# Read the whole list through afdata (exact bytes, UTF-8 checked).
content=$(afdata text lines "$list" --raw) || die "cannot read list.txt as UTF-8 lines"

typeset -a names
typeset -A seen
typeset -a lines
line=""
name=""
src=""
dst=""

if [[ -n $content ]]; then
  lines=("${(@f)content}")
  for line in "${lines[@]}"; do
    name=${line%$'\r'}
    [[ -n $name ]] || continue

    [[ $name != "." && $name != ".." ]] || die "invalid name: $name"
    [[ $name != */* ]] || die "name contains a slash: $name"
    [[ $name != *\\* ]] || die "name contains a backslash: $name"

    if (( ${+seen[$name]} )); then
      die "repeated name: $name"
    fi
    seen[$name]=1

    src=$src_dir/$name
    dst=$out_dir/$name

    [[ -f $src && ! -L $src ]] || die "missing or non-regular input: $name"
    [[ ! -e $dst && ! -L $dst ]] || die "target already exists: $name"

    names+=("$name")
  done
fi

# Nothing listed: valid, nothing to do.
if (( ${#names[@]} == 0 )); then
  exit 0
fi

typeset -a created
for name in "${names[@]}"; do
  src=$src_dir/$name
  dst=$out_dir/$name
  if ! afdata file copy "$src" "$dst" --under "$root" >/dev/null; then
    for made in "${created[@]}"; do
      rm -f -- "$made"
    done
    die "copy failed: $name"
  fi
  created+=("$dst")
done

exit 0
