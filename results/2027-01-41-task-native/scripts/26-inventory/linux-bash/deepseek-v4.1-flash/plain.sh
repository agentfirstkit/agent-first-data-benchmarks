#!/bin/bash
set -euo pipefail
export LC_ALL=C

if (( $# < 1 )); then
    exit 1
fi

root=$1

if [[ -z "$root" || ! -d "$root" ]]; then
    exit 1
fi

data="$root/data"
inventory="$root/inventory.json"

if [[ -L "$data" || ! -d "$data" ]]; then
    exit 1
fi

if [[ -d "$inventory" ]]; then
    exit 1
fi

json_escape() {
    local s=$1
    if [[ "$s" != *[\"\\[:cntrl:]]* ]]; then
        printf '%s' "$s"
        return 0
    fi

    local out="" ch i code esc
    local len=${#s}
    for ((i = 0; i < len; i++)); do
        ch=${s:i:1}
        case $ch in
            '\')  out+='\\' ;;
            '"')  out+='\"' ;;
            $'\b') out+='\b' ;;
            $'\f') out+='\f' ;;
            $'\n') out+='\n' ;;
            $'\r') out+='\r' ;;
            $'\t') out+='\t' ;;
            [[:cntrl:]])
                printf -v code '%d' "'$ch"
                printf -v esc '\\u%04x' "$code"
                out+=$esc
                ;;
            *)
                out+=$ch
                ;;
        esac
    done
    printf '%s' "$out"
}

json=$(
    (
        cd -- "$data" || exit 1
        find -P . -type f -name '*.txt' -print0 | LC_ALL=C sort -z
    ) | {
        printf '['
        first=1
        while IFS= read -r -d '' entry; do
            rel=${entry#./}
            if (( first )); then
                first=0
            else
                printf ','
            fi
            printf '"'
            json_escape "$rel"
            printf '"'
        done
        printf ']'
    }
)

tmp=""
cleanup() {
    if [[ -n "$tmp" ]]; then
        rm -f -- "$tmp" 2>/dev/null || true
    fi
}
trap cleanup EXIT

tmp=$(mktemp -- "$root/.inventory.json.tmp.XXXXXX")
printf '%s\n' "$json" > "$tmp"
mv -f -- "$tmp" "$inventory"
tmp=""
exit 0
