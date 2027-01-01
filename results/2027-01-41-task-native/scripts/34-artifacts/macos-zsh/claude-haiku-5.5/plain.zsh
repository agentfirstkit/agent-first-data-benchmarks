#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Copies exactly two regular *.zip files found anywhere under ROOT/build
# (hidden entries included) into the existing ROOT/stage directory.
emulate -L zsh
setopt nounset no_glob

fail() {
  print -u2 -- "error: $*"
  exit 1
}

(( $# == 1 )) || fail "usage: solution.zsh ROOT"

local arg=$1
[[ -n $arg ]] || fail "ROOT is empty"

# Make the path unambiguous even when it starts with '-'.
local root=$arg
[[ $root == /* ]] || root=./$root

[[ -d $root && ! -L $root ]] || fail "ROOT is not a directory: $arg"

local build=$root/build
local stage=$root/stage
[[ -d $build && ! -L $build ]] || fail "missing build directory"
[[ -d $stage && ! -L $stage ]] || fail "missing stage directory"

# Links are not allowed anywhere in the build tree.
local links st
links=$(find "$build" -type l -print -quit)
st=$?
(( st == 0 )) || fail "cannot scan build directory"
[[ -z $links ]] || fail "links are not allowed in build"

# Collect regular files whose names end in literal, case-sensitive .zip.
typeset -a found
found=()
local p
find "$build" -type f -print0 | while IFS= read -r -d '' p; do
  if [[ ${p:t} == *.zip ]]; then
    found+=("$p")
  fi
done
st=${pipestatus[1]}
(( st == 0 )) || fail "cannot scan build directory"

(( ${#found} == 2 )) || fail "expected exactly 2 .zip files, found ${#found}"

local src1=${found[1]} src2=${found[2]}
local base1=${src1:t} base2=${src2:t}
[[ $base1 != "$base2" ]] || fail "duplicate basename: $base1"

local dst1=$stage/$base1 dst2=$stage/$base2
local d
for d in "$dst1" "$dst2"; do
  [[ ! -e $d && ! -L $d ]] || fail "destination already exists: ${d:t}"
done

for p in "$src1" "$src2"; do
  [[ -f $p && ! -L $p ]] || fail "not a regular file: ${p:t}"
done

# Copy the first file; roll back on any failure.
cp -- "$src1" "$dst1"
st=$?
if (( st != 0 )); then
  rm -f -- "$dst1"
  fail "copy failed for ${base1}"
fi
cmp -s -- "$src1" "$dst1"
st=$?
if (( st != 0 )); then
  rm -f -- "$dst1"
  fail "verification failed for ${base1}"
fi

# Copy the second file; roll back both on any failure.
cp -- "$src2" "$dst2"
st=$?
if (( st != 0 )); then
  rm -f -- "$dst2" "$dst1"
  fail "copy failed for ${base2}"
fi
cmp -s -- "$src2" "$dst2"
st=$?
if (( st != 0 )); then
  rm -f -- "$dst2" "$dst1"
  fail "verification failed for ${base2}"
fi

exit 0
