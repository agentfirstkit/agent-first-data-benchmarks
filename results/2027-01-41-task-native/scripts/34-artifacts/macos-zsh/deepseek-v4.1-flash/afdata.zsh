#!/bin/zsh

set -u

fail() {
    print -u2 -- "solution.zsh: $1"
    exit 1
}

if (( $# != 1 )); then
    fail "usage: solution.zsh ROOT"
fi

root=$1
if [[ -z "$root" || -L "$root" || ! -d "$root" ]]; then
    fail "ROOT must be an existing directory"
fi

build="$root/build"
stage="$root/stage"

if [[ -L "$build" || ! -d "$build" ]]; then
    fail "build/ must be an existing directory"
fi
if [[ -L "$stage" || ! -d "$stage" ]]; then
    fail "stage/ must be an existing directory"
fi

afdata file stage \
    --destination="$stage" \
    --directory="$build" \
    --recursive \
    --suffix=".zip" \
    --require-count="2" \
    --max-input-bytes="1073741824" \
    --under="$root"
rc=$?
if (( rc != 0 )); then
    exit "$rc"
fi

exit 0
