#!/bin/zsh

setopt pipefail

fail() {
  print -u2 -r -- "solution.zsh: $*"
  exit 1
}

if (( $# != 1 )); then
  fail 'usage: solution.zsh ROOT'
fi

root=$1
build="$root/build"
stage="$root/stage"

if [[ ! -d "$root" || -L "$root" ]]; then
  fail 'ROOT must be an existing directory and not a symbolic link'
fi
if [[ ! -d "$build" || -L "$build" ]]; then
  fail 'ROOT/build must be an existing directory and not a symbolic link'
fi
if [[ ! -d "$stage" || -L "$stage" ]]; then
  fail 'ROOT/stage must be an existing directory and not a symbolic link'
fi

# NUL-delimited relative paths preserve spaces and line breaks in names.
rels=()
afdata file list "$build" --suffix .zip --recursive --relative --to nul --raw |
  while IFS= read -r -d '' rel; do
    rels+=("$rel")
  done
list_status=$?
if (( list_status != 0 )); then
  fail 'could not list ZIP files under ROOT/build'
fi

if (( ${#rels} != 2 )); then
  fail "expected exactly two regular .zip files under ROOT/build; found ${#rels}"
fi

first_rel=$rels[1]
second_rel=$rels[2]
first_base=${first_rel:t}
second_base=${second_rel:t}
if [[ "$first_base" == "$second_base" ]]; then
  fail 'the two ZIP files have duplicate basenames'
fi

# Ensure every discovered path is a regular file and has no linked directory
# component. afdata's listing itself includes regular files only.
for rel in "${rels[@]}"; do
  remaining=$rel
  cursor=$build
  while [[ "$remaining" == */* ]]; do
    component=${remaining%%/*}
    remaining=${remaining#*/}
    cursor="$cursor/$component"
    if [[ -L "$cursor" || ! -d "$cursor" ]]; then
      fail "ZIP path contains a linked or invalid directory component: $rel"
    fi
  done
  source="$build/$rel"
  if [[ -L "$source" || ! -f "$source" ]]; then
    fail "ZIP input is not a regular file: $rel"
  fi
done

first_dest="$stage/$first_base"
second_dest="$stage/$second_base"
for dest in "$first_dest" "$second_dest"; do
  if [[ -e "$dest" || -L "$dest" ]]; then
    fail "destination already exists: $dest"
  fi
done

# Copy only after the complete input and destination preflight has passed.
# Remove any newly created output if an unexpected copy failure occurs.
afdata file copy "$build/$first_rel" "$first_dest" --verify-content >/dev/null
copy_status=$?
if (( copy_status != 0 )); then
  if [[ -e "$first_dest" || -L "$first_dest" ]]; then
    afdata file remove "$first_dest" >/dev/null
    cleanup_status=$?
    if (( cleanup_status != 0 )); then
      print -u2 -r -- "solution.zsh: failed to clean up $first_dest"
    fi
  fi
  fail "could not copy ZIP input: $first_rel"
fi

afdata file copy "$build/$second_rel" "$second_dest" --verify-content >/dev/null
copy_status=$?
if (( copy_status != 0 )); then
  if [[ -e "$second_dest" || -L "$second_dest" ]]; then
    afdata file remove "$second_dest" >/dev/null
    cleanup_status=$?
    if (( cleanup_status != 0 )); then
      print -u2 -r -- "solution.zsh: failed to clean up $second_dest"
    fi
  fi
  afdata file remove "$first_dest" >/dev/null
  cleanup_status=$?
  if (( cleanup_status != 0 )); then
    print -u2 -r -- "solution.zsh: failed to clean up $first_dest"
  fi
  fail "could not copy ZIP input: $second_rel"
fi

exit 0
