#!/bin/bash

set +e
set +u
set +f
shopt -u failglob nocaseglob nocasematch
unset GLOBIGNORE

fail() {
    printf 'solution.sh: %s\n' "$1" >&2
    exit 1
}

if (( $# < 1 )); then
    fail 'ROOT is required'
fi

if ! cd -- "$1"; then
    fail 'ROOT is not an accessible directory'
fi
root_abs=$(pwd -P) || fail 'cannot determine ROOT'

if [[ ! -d build || -L build ]]; then
    fail 'build/ must be an existing directory'
fi
if [[ ! -d stage || -L stage ]]; then
    fail 'stage/ must be an existing directory'
fi

shopt -s dotglob globstar nullglob
declare -a archives=()
for path in build/**/*; do
    if [[ -f $path && ! -L $path && $path == *.zip ]]; then
        archives+=("$path")
    fi
done

if (( ${#archives[@]} != 2 )); then
    fail 'build/ must contain exactly two regular .zip files'
fi

base1=${archives[0]##*/}
base2=${archives[1]##*/}
if [[ $base1 == "$base2" ]]; then
    fail 'the .zip files have duplicate basenames'
fi

if [[ -e stage/$base1 || -L stage/$base1 ]]; then
    fail "destination already exists: stage/$base1"
fi
if [[ -e stage/$base2 || -L stage/$base2 ]]; then
    fail "destination already exists: stage/$base2"
fi

tmpdir=
installed1=0
installed2=0
cleanup() {
    if (( installed2 )); then
        if ! afdata file remove "stage/$base2" --under "$root_abs" >/dev/null; then
            printf 'solution.sh: cleanup failed for stage/%s\n' "$base2" >&2
        fi
        installed2=0
    fi
    if (( installed1 )); then
        if ! afdata file remove "stage/$base1" --under "$root_abs" >/dev/null; then
            printf 'solution.sh: cleanup failed for stage/%s\n' "$base1" >&2
        fi
        installed1=0
    fi
    if [[ -n $tmpdir ]]; then
        if ! afdata file remove "$tmpdir" --under "$root_abs" >/dev/null; then
            printf 'solution.sh: cleanup failed for %s\n' "$tmpdir" >&2
        fi
        tmpdir=
    fi
}
trap cleanup EXIT

n=0
while :; do
    candidate="stage/.zip-stage-${BASHPID}-${n}"
    if [[ -e $candidate || -L $candidate ]]; then
        ((n += 1))
        continue
    fi
    if mkdir -- "$candidate"; then
        tmpdir=$candidate
        break
    fi
    fail 'cannot create a staging directory'
done

if ! afdata file copy "${archives[0]}" "$tmpdir/$base1" --under "$root_abs" --verify-content >/dev/null; then
    fail "cannot stage ${archives[0]}"
fi
if ! afdata file copy "${archives[1]}" "$tmpdir/$base2" --under "$root_abs" --verify-content >/dev/null; then
    fail "cannot stage ${archives[1]}"
fi

if ! afdata file rename "$tmpdir/$base1" "stage/$base1" --under "$root_abs" >/dev/null; then
    fail "cannot publish stage/$base1"
fi
installed1=1
if ! afdata file rename "$tmpdir/$base2" "stage/$base2" --under "$root_abs" >/dev/null; then
    fail "cannot publish stage/$base2"
fi
installed2=1

if ! afdata file remove "$tmpdir" --under "$root_abs" >/dev/null; then
    fail 'cannot remove the staging directory'
fi
tmpdir=
installed1=0
installed2=0
exit 0
