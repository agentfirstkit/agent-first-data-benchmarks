#!/bin/zsh -f

fail() {
  print -u2 -- "solution.zsh: $1"
  exit 1
}

if (( $# < 1 )); then
  fail "ROOT argument is required"
fi

root_arg=$1
if [[ $root_arg == /* ]]; then
  root=$root_arg
else
  root="$PWD/$root_arg"
fi

if [[ ! -d $root ]]; then
  fail "ROOT is not a directory"
fi

input="$root/input.bin"
destination="$root/preview.bin"

if [[ ! -f $input || -L $input || ! -r $input ]]; then
  fail "input.bin must be a readable regular file"
fi

if [[ -e $destination || -L $destination ]]; then
  fail "preview.bin already exists"
fi

stage_copy=
stage_preview=
cleanup() {
  if [[ -n $stage_copy && ( -e $stage_copy || -L $stage_copy ) ]]; then
    rm -f "$stage_copy"
  fi
  if [[ -n $stage_preview && ( -e $stage_preview || -L $stage_preview ) ]]; then
    rm -f "$stage_preview"
  fi
}
trap cleanup EXIT

stage_copy=$(mktemp "$root/.preview-copy.XXXXXXXX") || fail "could not create staging file"
if ! afdata file copy "$input" "$stage_copy" --replace --output plain >/dev/null; then
  fail "could not stage input.bin"
fi

stage_preview=$(mktemp "$root/.preview-output.XXXXXXXX") || fail "could not create output staging file"
if ! head -c 17 "$stage_copy" > "$stage_preview"; then
  fail "could not create preview bytes"
fi

if ! afdata file rename "$stage_preview" "$destination" --output plain >/dev/null; then
  fail "could not publish preview.bin"
fi
