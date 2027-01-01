#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Copies exactly two regular *.zip files found anywhere under ROOT/build/
# (hidden entries included) into ROOT/stage/, by basename. Nothing is unpacked.
emulate -L zsh
setopt extended_glob no_nomatch

die() {
  print -r -- "error: $*" >&2
  exit 1
}

(( $# == 1 )) || die "usage: solution.zsh ROOT"
root=$1
[[ -n $root ]] || die "ROOT is empty"
[[ ! -L $root ]] || die "ROOT is a link"
[[ -d $root ]] || die "ROOT is not a directory"
cd -- "$root" || die "cannot enter ROOT"
root_abs=$(pwd -P) || die "cannot resolve ROOT"

[[ ! -L build ]] || die "build is a link"
[[ -d build ]] || die "missing build directory"
[[ ! -L stage ]] || die "stage is a link"
[[ -d stage ]] || die "missing stage directory"

# Links named *.zip anywhere under build are invalid input.
links=( build/**/*.zip(@DN) )
(( ${#links} == 0 )) || die "symbolic link named *.zip found under build"

# Cross-check: regular *.zip files found by the shell (D includes hidden).
shell_files=( build/**/*.zip(.DN) )

# Regular *.zip files found by afdata (recursive, hidden included, literal suffix).
list_out=$(afdata file list build --recursive --suffix .zip --relative --raw --to lines) \
  || die "afdata file list failed"
rels=( ${(f)list_out} )

(( ${#rels} == 2 )) || die "expected exactly 2 regular .zip files under build, found ${#rels}"
(( ${#shell_files} == 2 )) || die "file discovery mismatch"

names=( ${rels:t} )
uniq=( ${(u)names} )
(( ${#uniq} == ${#names} )) || die "duplicate basenames among .zip files"

for rel in $rels; do
  [[ -n $rel && -f build/$rel && ! -L build/$rel ]] || die "not a regular file: build/$rel"
  [[ -r build/$rel ]] || die "source not readable: build/$rel"
  dst=stage/${rel:t}
  [[ ! -e $dst && ! -L $dst ]] || die "destination exists: $dst"
done

copied=()
for rel in $rels; do
  src=build/$rel
  dst=stage/${rel:t}
  copied+=( $dst )
  if ! afdata file copy "$src" "$dst" --under "$root_abs" --verify-content >/dev/null; then
    for d in $copied; do
      rm -f -- "$d"
    done
    die "copy failed: $src"
  fi
done

exit 0
