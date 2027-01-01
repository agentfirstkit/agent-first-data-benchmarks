#!/bin/bash

# Build ROOT/inventory.json from regular .txt files under ROOT/data.

if (( $# < 1 )); then
    printf 'usage: %s ROOT [ARGS...]\n' "${0##*/}" >&2
    exit 1
fi

root=$1
if [[ ! -d $root ]]; then
    printf 'ROOT is not a directory: %s\n' "$root" >&2
    exit 1
fi
if ! cd -- "$root"; then
    printf 'cannot enter ROOT: %s\n' "$root" >&2
    exit 1
fi

if [[ ! -d data || -L data ]]; then
    printf 'data/ is missing or is not a directory\n' >&2
    exit 1
fi
if [[ -L inventory.json || -d inventory.json || ( -e inventory.json && ! -f inventory.json ) ]]; then
    printf 'inventory.json exists but is not a regular file\n' >&2
    exit 1
fi

export LC_ALL=C
list_tmp=
output_tmp=
cleanup() {
    if [[ -n $list_tmp ]]; then
        rm -f -- "$list_tmp"
    fi
    if [[ -n $output_tmp ]]; then
        rm -f -- "$output_tmp"
    fi
}
trap cleanup EXIT

list_tmp=$(mktemp -- '.inventory.list.XXXXXX') || {
    printf 'cannot create temporary inventory list\n' >&2
    exit 1
}

if ! find data -type f -name '*.txt' -print0 > "$list_tmp"; then
    printf 'cannot enumerate data/\n' >&2
    exit 1
fi
if ! iconv -f UTF-8 -t UTF-8 "$list_tmp" > /dev/null; then
    printf 'a path is not valid UTF-8\n' >&2
    exit 1
fi
if ! sort -z -o "$list_tmp" -- "$list_tmp"; then
    printf 'cannot sort inventory paths\n' >&2
    exit 1
fi

output_tmp=$(mktemp -- '.inventory.json.XXXXXX') || {
    printf 'cannot create temporary inventory output\n' >&2
    exit 1
}

json_escape() {
    local text=$1 index char byte
    for (( index = 0; index < ${#text}; index++ )); do
        char=${text:index:1}
        printf -v byte '%d' "'$char" || return 1
        case $byte in
            34) printf '%s' '\"' || return 1 ;;
            92) printf '%s' '\\' || return 1 ;;
            8)  printf '%s' '\b' || return 1 ;;
            9)  printf '%s' '\t' || return 1 ;;
            10) printf '%s' '\n' || return 1 ;;
            12) printf '%s' '\f' || return 1 ;;
            13) printf '%s' '\r' || return 1 ;;
            *)
                if (( byte < 32 )); then
                    printf '\\u%04x' "$byte" || return 1
                else
                    printf '%s' "$char" || return 1
                fi
                ;;
        esac
    done
}

write_inventory() {
    local path relative first=1
    printf '[\n' || return 1
    while IFS= read -r -d '' path; do
        relative=${path#data/}
        if (( first )); then
            printf '  "' || return 1
            first=0
        else
            printf ',\n  "' || return 1
        fi
        json_escape "$relative" || return 1
        printf '"' || return 1
    done < "$list_tmp"
    if (( first )); then
        printf ']\n' || return 1
    else
        printf '\n]\n' || return 1
    fi
}

if ! write_inventory > "$output_tmp"; then
    printf 'cannot write inventory JSON\n' >&2
    exit 1
fi

if ! rm -f -- "$list_tmp"; then
    printf 'cannot remove temporary inventory list\n' >&2
    exit 1
fi
list_tmp=

if ! mv -f -- "$output_tmp" inventory.json; then
    printf 'cannot install inventory.json\n' >&2
    exit 1
fi
output_tmp=
trap - EXIT
exit 0
