#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Copies exactly two regular *.zip files found anywhere under ROOT/build
# (hidden entries included) into the existing ROOT/stage by basename.
# Nothing is unpacked. Invalid input leaves every file unchanged.

set -u

fail() {
    printf 'error: %s\n' "$1" >&2
    exit "${2:-1}"
}

[ "$#" -ge 1 ] || fail "usage: $0 ROOT [ARGS...]" 2
root=$1

# Directory checks (no links).
[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT is not a directory: $root"
build=$root/build
stage=$root/stage
[ -d "$build" ] && [ ! -L "$build" ] || fail "missing build directory"
[ -d "$stage" ] && [ ! -L "$stage" ] || fail "missing stage directory"

# Enumerate regular .zip files via afdata (NUL-separated, exact bytes).
exec 3< <(afdata file list "$build" --recursive --suffix .zip --to nul --raw)
list_pid=$!
files=()
mapfile -d '' -t files <&3
exec 3<&-
wait "$list_pid"
list_rc=$?
[ "$list_rc" -eq 0 ] || fail "failed to list build directory" 1

[ "${#files[@]}" -eq 2 ] || fail "expected exactly 2 .zip files, found ${#files[@]}"

# Validate everything before changing anything.
bases=()
for src in "${files[@]}"; do
    [ -f "$src" ] && [ ! -L "$src" ] || fail "not a regular file: $src"
    base=${src##*/}
    case $base in
        *.zip) ;;
        *) fail "not a .zip name: $base" ;;
    esac
    [ -n "$base" ] || fail "empty basename: $src"
    for b in "${bases[@]}"; do
        [ "$b" != "$base" ] || fail "duplicate basename: $base"
    done
    bases+=("$base")
    dst=$stage/$base
    if [ -e "$dst" ] || [ -L "$dst" ]; then
        fail "destination already exists: $dst"
    fi
done

# Copy; roll back the first copy if the second fails.
done_dsts=()
i=0
for src in "${files[@]}"; do
    dst=$stage/${bases[$i]}
    i=$((i + 1))
    if ! afdata file copy "$src" "$dst" --under "$root" >/dev/null; then
        for d in "${done_dsts[@]}"; do
            rm -f -- "$d"
        done
        fail "copy failed: $src"
    fi
    done_dsts+=("$dst")
done

exit 0
