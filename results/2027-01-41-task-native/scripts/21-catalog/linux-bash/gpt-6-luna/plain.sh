#!/bin/bash
set -e

# Publish ROOT/catalog.json from the SVG files beneath ROOT/drawings.

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

if (( $# != 1 )); then
    fail 'usage: solution.sh ROOT'
fi

root=$1
export LC_ALL=C
if [[ -z $root ]] || ! cd -- "$root"; then
    fail 'ROOT must be an accessible directory'
fi

if [[ ! -d drawings || -L drawings ]]; then
    fail 'ROOT/drawings must be a directory'
fi
if [[ -e catalog.json || -L catalog.json ]]; then
    if [[ ! -f catalog.json || -L catalog.json ]]; then
        fail 'ROOT/catalog.json must be a regular file if it exists'
    fi
fi

raw=
sorted=
report=
cleanup() {
    [[ -z $raw ]] || rm -f -- "$raw"
    [[ -z $sorted ]] || rm -f -- "$sorted"
    [[ -z $report ]] || rm -f -- "$report"
}
trap cleanup EXIT

raw=$(mktemp -- '.catalog.raw.XXXXXX') || fail 'cannot create temporary file'
sorted=$(mktemp -- '.catalog.sorted.XXXXXX') || fail 'cannot create temporary file'
report=$(mktemp -- '.catalog.report.XXXXXX') || fail 'cannot create temporary file'

if ! find drawings -type f -name '*.svg' -print0 > "$raw"; then
    fail 'cannot scan ROOT/drawings'
fi

# Reject names that cannot be represented as Unicode JSON strings.
if ! iconv -f UTF-8 -t UTF-8 "$raw" > /dev/null; then
    fail 'a matching path is not valid UTF-8'
fi

# For valid UTF-8, byte order is Unicode code-point order.
if ! LC_ALL=C sort -z -- "$raw" > "$sorted"; then
    fail 'cannot sort matching paths'
fi

json_string() {
    local value=$1 char code i
    printf '"'
    for ((i = 0; i < ${#value}; i++)); do
        char=${value:i:1}
        case $char in
            '"') printf '\\"' ;;
            $'\\') printf '\\\\' ;;
            *)
                printf -v code '%d' "'${char}"
                if (( code < 32 )); then
                    printf '\\u%04x' "$code"
                else
                    printf '%s' "$char"
                fi
                ;;
        esac
    done
    printf '"'
}

{
    printf '['
    first=1
    while IFS= read -r -d '' path; do
        relative=${path#drawings/}
        if (( first )); then
            printf '\n'
            first=0
        else
            printf ',\n'
        fi
        printf '  '
        json_string "$relative"
    done < "$sorted"
    if (( first )); then
        printf ']\n'
    else
        printf '\n]\n'
    fi
} > "$report" || fail 'cannot write catalog report'

if ! mv -f -- "$report" catalog.json; then
    fail 'cannot publish catalog.json'
fi
report=
exit 0
