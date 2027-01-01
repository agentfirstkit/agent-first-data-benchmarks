#!/bin/bash
set -euo pipefail
export LC_ALL=C

tmp=""
cleanup() {
    if [ -n "${tmp:-}" ] && { [ -e "$tmp" ] || [ -L "$tmp" ]; }; then
        rm -f -- "$tmp" || true
    fi
}
trap cleanup EXIT

if [ "$#" -lt 1 ]; then
    printf '%s\n' "usage: solution.sh ROOT" >&2
    exit 2
fi

root=$1
if [ -z "$root" ] || [ ! -d "$root" ]; then
    printf '%s\n' "error: ROOT is not a directory" >&2
    exit 1
fi

drawings="$root/drawings"
if [ -L "$drawings" ] || [ ! -d "$drawings" ]; then
    printf '%s\n' "error: missing drawings directory" >&2
    exit 1
fi

catalog="$root/catalog.json"
if [ -L "$catalog" ]; then
    printf '%s\n' "error: catalog.json is not a regular file" >&2
    exit 1
fi
if [ -e "$catalog" ] && [ ! -f "$catalog" ]; then
    printf '%s\n' "error: catalog.json is not a regular file" >&2
    exit 1
fi

json_quote() {
    local s=$1
    local i=0 len=${#s} ch n
    printf '"'
    while [ "$i" -lt "$len" ]; do
        ch=${s:i:1}
        case $ch in
            '"') printf '\\"' ;;
            '\') printf '\\\\' ;;
            $'\n') printf '\\n' ;;
            $'\r') printf '\\r' ;;
            $'\t') printf '\\t' ;;
            $'\b') printf '\\b' ;;
            $'\f') printf '\\f' ;;
            *)
                printf -v n '%d' "'$ch"
                if [ "$n" -lt 32 ]; then
                    printf '\\u%04x' "$n"
                else
                    printf '%s' "$ch"
                fi
                ;;
        esac
        i=$((i + 1))
    done
    printf '"'
}

tmp=$(mktemp -- "$root/.catalog.json.XXXXXX")

find_path=$drawings
case $find_path in
    -*) find_path="./$find_path" ;;
esac

find "$find_path" -type f -name '*.svg' -printf '%P\0' |
    sort -z |
    {
        printf '['
        first=1
        while IFS= read -r -d '' rel; do
            if [ "$first" -eq 1 ]; then
                first=0
            else
                printf ','
            fi
            json_quote "$rel"
        done
        printf ']\n'
    } > "$tmp"

chmod 0644 -- "$tmp"
mv -f -- "$tmp" "$catalog"
tmp=""
