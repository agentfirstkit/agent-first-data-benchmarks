#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Creates ROOT/preview.bin holding the first 17 bytes of ROOT/input.bin
# (or all of them if shorter). Refuses a missing input or any existing
# destination. Leaves ROOT unchanged on failure.

emulate -L zsh
setopt err_return no_unset

readonly INPUT_NAME='input.bin'
readonly DEST_NAME='preview.bin'
readonly LIMIT=17

tmp=''

cleanup() {
  if [[ -n "$tmp" && -e "$tmp" ]]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

fail() {
  print -u2 -- "error: $1"
  exit "${2:-1}"
}

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root=$1
[[ -n "$root" ]] || fail "ROOT is empty"
[[ -L "$root" ]] && fail "ROOT is a link"
[[ -d "$root" ]] || fail "ROOT is not a directory"

input="$root/$INPUT_NAME"
dest="$root/$DEST_NAME"

[[ -L "$input" ]] && fail "input is a link"
[[ -f "$input" ]] || fail "input is missing or not a regular file"
[[ -r "$input" ]] || fail "input is not readable"
[[ -e "$dest" || -L "$dest" ]] && fail "destination already exists"

# Stage the truncated bytes in a private temporary file inside ROOT.
tmp="$root/.preview.stage.$$"
[[ -e "$tmp" || -L "$tmp" ]] && fail "staging name is taken"
set -C
: > "$tmp" || fail "cannot create staging file"
set +C

head -c "$LIMIT" -- "$input" >| "$tmp" || fail "cannot read input bytes"

# Publish with afdata: refuses an existing destination and stays under ROOT.
afdata file copy "$tmp" "$dest" --under "$root" >/dev/null || fail "publish failed"

[[ -f "$dest" && ! -L "$dest" ]] || fail "destination was not created"

exit 0
