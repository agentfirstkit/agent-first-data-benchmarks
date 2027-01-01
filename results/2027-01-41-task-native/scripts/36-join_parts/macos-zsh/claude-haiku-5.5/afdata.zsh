#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Creates ROOT/bundle.bin = bytes of ROOT/first.bin followed by ROOT/second.bin.
# Validates everything before writing. Refuses an existing bundle.bin.

emulate -L zsh
setopt err_return no_unset

fail() {
  print -u2 -- "error: $1"
  exit 1
}

tmp=""
cleanup() {
  if [[ -n $tmp && -e $tmp ]]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

[[ $# -eq 1 ]] || fail "usage: solution.zsh ROOT"
arg=$1
[[ -n $arg ]] || fail "ROOT is empty"
[[ ! -L $arg ]] || fail "ROOT is a symbolic link"
[[ -d $arg ]] || fail "ROOT is not a directory"

root=$(cd -P -- "$arg" && pwd -P) || fail "cannot resolve ROOT"
[[ -n $root && -d $root ]] || fail "cannot resolve ROOT"

first="$root/first.bin"
second="$root/second.bin"
dest="$root/bundle.bin"

# Inputs: must exist as regular files, not links.
[[ -e $first || -L $first ]] || fail "first.bin missing"
[[ ! -L $first ]] || fail "first.bin is a link"
[[ -f $first ]] || fail "first.bin is not a regular file"
[[ -r $first ]] || fail "first.bin is not readable"

[[ -e $second || -L $second ]] || fail "second.bin missing"
[[ ! -L $second ]] || fail "second.bin is a link"
[[ -f $second ]] || fail "second.bin is not a regular file"
[[ -r $second ]] || fail "second.bin is not readable"

# Destination must not exist in any form.
if [[ -e $dest || -L $dest ]]; then
  fail "bundle.bin already exists"
fi

# Stage in ROOT (same filesystem), then install with afdata.
tmp=$(mktemp -u -- "$root/.bundle.bin.tmp.XXXXXX") || fail "cannot allocate staging name"
[[ -n $tmp && ! -e $tmp && ! -L $tmp ]] || fail "cannot allocate staging name"

set -o noclobber
: >| "$tmp" || fail "cannot create staging file"
cat -- "$first" "$second" >| "$tmp"
cat_status=$?
set +o noclobber
(( cat_status == 0 )) || fail "concatenation failed"

# Install with afdata: refuses an existing destination, verifies staged bytes.
afdata file copy "$tmp" "$dest" --under "$root" --verify-content >/dev/null
copy_status=$?
(( copy_status == 0 )) || fail "afdata file copy failed"

[[ -f $dest && ! -L $dest ]] || fail "bundle.bin was not created"

rm -f -- "$tmp" || fail "cannot remove staging file"
tmp=""
exit 0
