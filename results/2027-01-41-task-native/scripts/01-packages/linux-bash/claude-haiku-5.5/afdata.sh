#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Reads every pyproject.toml under ROOT/src, validates project.name as a
# nonempty TOML string, and writes ROOT/names.json (sorted by code point,
# duplicates kept). Any invalid input exits nonzero without changing ROOT.

set -u
set -o pipefail
export LC_ALL=C

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

tmpout=""
listfile=""
cleanup() {
    if [ -n "$tmpout" ]; then rm -f -- "$tmpout"; fi
    if [ -n "$listfile" ]; then rm -f -- "$listfile"; fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

[ "$#" -ge 1 ] || fail "usage: solution.sh ROOT [ARGS...]"
root=$1

[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT is not a directory: $root"
[ -d "$root/src" ] && [ ! -L "$root/src" ] || fail "missing src directory under ROOT"

listfile=$(mktemp) || fail "cannot create temporary file"
find "$root/src" -type f -name pyproject.toml -print0 >"$listfile" || fail "cannot list files under src"

entries=()
while IFS= read -r -d '' f; do
    # Validate TOML/UTF-8 and that project.name is a string.
    raw=$(afdata read "$f" /project/name --raw --require-type string </dev/null) \
        || fail "invalid project.name (string required): $f"
    # Hex of the decoded bytes gives a byte-order sort key with no newline issues.
    hex=$(afdata read "$f" /project/name --raw --to text </dev/null | od -An -v -tx1 | tr -d ' \n') \
        || fail "cannot decode project.name: $f"
    [ -n "$hex" ] || fail "empty project.name: $f"
    entries+=("$hex"$'\t'"$raw")
done <"$listfile"

out='['
if [ "${#entries[@]}" -gt 0 ]; then
    sorted=$(printf '%s\n' "${entries[@]}" | sort) || fail "sort failed"
    first=1
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        json=${line#*$'\t'}
        if [ "$first" -eq 1 ]; then
            first=0
        else
            out+=','
        fi
        out+=$json
    done <<<"$sorted"
fi
out+=']'

tmpout=$(mktemp "$root/.names.json.XXXXXX") || fail "cannot create temporary file in ROOT"
printf '%s\n' "$out" >"$tmpout" || fail "cannot write names.json"
chmod "$(printf '%o' $(( 0666 & ~$(umask) )))" -- "$tmpout" || fail "cannot set names.json mode"
mv -f -- "$tmpout" "$root/names.json" || fail "cannot publish names.json"
tmpout=""
exit 0
