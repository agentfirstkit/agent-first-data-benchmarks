#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Writes ROOT/catalog.json: sorted JSON array of paths (relative to ROOT/drawings)
# of every regular file ending in .svg under ROOT/drawings, recursively.

export LC_ALL=C

if [ "$#" -ne 1 ]; then
    printf 'usage: %s ROOT\n' "$0" >&2
    exit 2
fi

root=$1

if [ ! -d "$root" ]; then
    printf 'error: ROOT is not a directory: %s\n' "$root" >&2
    exit 1
fi

drawings=$root/drawings
if [ ! -d "$drawings" ]; then
    printf 'error: missing directory: %s\n' "$drawings" >&2
    exit 1
fi

# Collect NUL-delimited relative paths (find run inside drawings).
found=()
mapfile -d '' -t found < <(cd -- "$drawings" && find . -type f -name '*.svg' -print0)

stripped=()
for p in "${found[@]}"; do
    stripped+=("${p#./}")
done

sorted=()
if [ "${#stripped[@]}" -gt 0 ]; then
    mapfile -d '' -t sorted < <(printf '%s\0' "${stripped[@]}" | sort -z)
fi

# JSON string escaping (bytes >= 0x80 pass through as UTF-8).
esc() {
    local s=$1 i ch rep
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\n'/\\n}
    s=${s//$'\r'/\\r}
    s=${s//$'\t'/\\t}
    s=${s//$'\b'/\\b}
    s=${s//$'\f'/\\f}
    for i in 1 2 3 4 5 6 7 11 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31; do
        printf -v ch "\\$(printf '%03o' "$i")"
        printf -v rep '\\u%04x' "$i"
        s=${s//"$ch"/$rep}
    done
    esc_result=$s
}

out='['
sep=''
for p in "${sorted[@]}"; do
    esc "$p"
    out+="$sep\"$esc_result\""
    sep=','
done
out+=']'

# Atomic replace: write to a temp file in ROOT, then rename over catalog.json.
tmp=$(mktemp "$root/.catalog.json.XXXXXX") || exit 1
trap 'rm -f -- "$tmp"' EXIT

if ! printf '%s\n' "$out" > "$tmp"; then
    exit 1
fi
if ! mv -f -- "$tmp" "$root/catalog.json"; then
    exit 1
fi
exit 0
