#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Copies the two *.zip regular files found anywhere under ROOT/build (hidden
# entries included) into the existing ROOT/stage directory, by basename.
# Nothing is unpacked. On any invalid input nothing is changed.

set -u

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

[[ $# -eq 1 ]] || fail "usage: $0 ROOT"

root=$1
[[ -n $root ]] || fail "ROOT must not be empty"

# Ensure the path cannot be mistaken for an option by find/cp/cmp.
case $root in
  /*|./*|../*) r=$root ;;
  *) r=./$root ;;
esac

[[ -d $r && ! -L $r ]] || fail "ROOT is not a directory: $root"

build=$r/build
stage=$r/stage

[[ -d $build && ! -L $build ]] || fail "missing build directory"
[[ -d $stage && ! -L $stage ]] || fail "missing stage directory"
[[ -r $build && -x $build ]] || fail "build directory not searchable"
[[ -w $stage && -x $stage ]] || fail "stage directory not writable"

# Verify that the traversal itself succeeds (find errors are otherwise hidden
# by process substitution).
find "$build" -type f -name '*.zip' -printf '' || fail "cannot scan build directory"

files=()
mapfile -d '' -t files < <(find "$build" -type f -name '*.zip' -print0)
count=${#files[@]}
(( count == 2 )) || fail "expected exactly 2 .zip files under build, found $count"

for src in "${files[@]}"; do
  [[ -f $src && ! -L $src && -r $src ]] || fail "not a readable regular file: $src"
done

name1=${files[0]##*/}
name2=${files[1]##*/}
[[ -n $name1 && -n $name2 ]] || fail "empty basename"
[[ $name1 != "$name2" ]] || fail "duplicate basename: $name1"

dst1=$stage/$name1
dst2=$stage/$name2
for dst in "$dst1" "$dst2"; do
  if [[ -e $dst || -L $dst ]]; then
    fail "destination already exists: ${dst##*/}"
  fi
done

created=()
rollback() {
  local d
  for d in "${created[@]}"; do
    if [[ -e $d || -L $d ]]; then
      rm -f -- "$d"
    fi
  done
}

dsts=("$dst1" "$dst2")
for i in 0 1; do
  created+=("${dsts[i]}")
  if ! cp -- "${files[i]}" "${dsts[i]}"; then
    rollback
    fail "copy failed: ${files[i]##*/}"
  fi
  if ! cmp -s -- "${files[i]}" "${dsts[i]}"; then
    rollback
    fail "verification failed: ${files[i]##*/}"
  fi
done

exit 0
