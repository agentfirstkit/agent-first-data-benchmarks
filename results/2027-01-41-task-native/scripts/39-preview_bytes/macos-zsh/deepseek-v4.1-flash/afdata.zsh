#!/bin/zsh -f
set -u

if (( $# != 1 )); then
    print -u2 -- "error: expected exactly one argument (ROOT)"
    exit 1
fi

arg_root=$1
if [[ -z "$arg_root" ]]; then
    print -u2 -- "error: ROOT must not be empty"
    exit 1
fi

root=$arg_root
if [[ "$root" != /* ]]; then
    root="./$root"
fi

fail() {
    print -u2 -- "error: $1"
    exit 1
}

tmp=''
cleanup() {
    if [[ -n "$tmp" && ( -e "$tmp" || -L "$tmp" ) ]]; then
        afdata file remove "$tmp" --under "$root" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

root_check=$root
while [[ "$root_check" == */ && "$root_check" != / ]]; do
    root_check=${root_check%/}
done
if [[ ! -d "$root" || -L "$root_check" ]]; then
    fail "ROOT must be an existing directory"
fi

input="$root/input.bin"
dest="$root/preview.bin"

if [[ ! -f "$input" || -L "$input" ]]; then
    fail "input.bin must be a regular file"
fi
if [[ ! -r "$input" ]]; then
    fail "input.bin is not readable"
fi
if [[ -e "$dest" || -L "$dest" ]]; then
    fail "preview.bin already exists"
fi

listed=$(afdata file list "$root" --name input.bin --require-count 1 --relative --raw --to lines 2>/dev/null) || fail "could not validate input.bin"
if [[ "$listed" != "input.bin" ]]; then
    fail "input.bin did not match the expected regular file"
fi

tmp=$(mktemp "$root/.preview.XXXXXXXX") || fail "could not create temporary file"

if ! head -c 17 "$input" > "$tmp"; then
    fail "could not read input.bin"
fi

if ! afdata file rename "$tmp" "$dest" --under "$root" >/dev/null 2>&1; then
    fail "could not create preview.bin"
fi

tmp=''
exit 0
