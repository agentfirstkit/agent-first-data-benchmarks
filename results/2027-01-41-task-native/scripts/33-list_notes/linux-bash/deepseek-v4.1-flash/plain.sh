#!/bin/bash
set -u
export LC_ALL=C

if [ "$#" -lt 1 ]; then
    exit 1
fi

root=$1
if [ -z "$root" ] || [ ! -d "$root" ]; then
    exit 1
fi

case $root in
    /*) notes="$root/notes" ;;
    *) notes="./$root/notes" ;;
esac
index="$root/index.json"

if [ ! -d "$notes" ] || [ -L "$notes" ]; then
    exit 1
fi
if [ ! -r "$notes" ] || [ ! -x "$notes" ]; then
    exit 1
fi
if [ ! -w "$root" ] || [ ! -x "$root" ]; then
    exit 1
fi
if [ -e "$index" ] || [ -L "$index" ]; then
    if [ -L "$index" ] || [ ! -f "$index" ]; then
        exit 1
    fi
fi

tmp=
cleanup() {
    if [ -n "${tmp:-}" ]; then
        rm -f -- "$tmp"
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp -- "$root/.index.json.tmp.XXXXXX") || exit 1

set -o pipefail
if ! find "$notes" -mindepth 1 -maxdepth 1 -type f -name '*.md' -printf '%f\0' |
    sort -z |
    {
        first=1
        printf '['
        while IFS= read -r -d '' name; do
            esc=$name
            esc=${esc//\\/\\\\}
            esc=${esc//\"/\\\"}
            esc=${esc//$'\t'/\\t}
            esc=${esc//$'\n'/\\n}
            if [ "$first" -eq 1 ]; then
                first=0
            else
                printf ','
            fi
            printf '"%s"' "$esc"
        done
        printf ']'
    } > "$tmp"
then
    exit 1
fi

if ! mv -f -- "$tmp" "$index"; then
    exit 1
fi
tmp=
exit 0
