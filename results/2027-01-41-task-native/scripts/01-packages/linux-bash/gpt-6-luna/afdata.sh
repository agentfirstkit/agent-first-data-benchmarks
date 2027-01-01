#!/bin/bash

if (( $# < 1 )); then
    exit 2
fi

case $1 in
    /*) if ! cd -- "$1"; then exit 1; fi ;;
    *) if ! cd -- "./$1"; then exit 1; fi ;;
esac
if [[ ! -d src || -L src ]]; then
    exit 1
fi

work=$(mktemp -d -- ./.names.XXXXXXXXXX) || exit 1
cleanup() {
    rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

paths=$work/paths
array=$work/array.json
item=$work/item.json
text=$work/name.txt
sorted=$work/sorted.json
output=$work/output
max_input=9007199254740991

if ! find src -type f -name pyproject.toml -print0 > "$paths"; then
    exit 1
fi
if ! printf '[' > "$array"; then
    exit 1
fi

count=0
while IFS= read -r -d '' file; do
    if ! afdata read "$file" /project/name --input-format toml --require-type string --max-input-bytes "$max_input" --raw > "$item"; then
        exit 1
    fi
    if ! afdata read "$file" /project/name --input-format toml --require-type string --max-input-bytes "$max_input" --raw --to text > "$text"; then
        exit 1
    fi
    if [[ ! -s "$text" ]]; then
        exit 1
    fi
    if (( count > 0 )); then
        if ! printf ',' >> "$array"; then
            exit 1
        fi
    fi
    if ! cat -- "$item" >> "$array"; then
        exit 1
    fi
    count=$((count + 1))
done < "$paths"

if ! printf ']\n' >> "$array"; then
    exit 1
fi
if ! afdata query "$array" --input-format json --sort --min-count "$count" --max-count "$count" --max-input-bytes "$max_input" --raw > "$sorted"; then
    exit 1
fi

if [[ ( -e names.json || -L names.json ) && ! -f names.json ]]; then
    exit 1
fi
if ! cat -- "$sorted" > "$output"; then
    exit 1
fi
if ! mv -f -- "$output" names.json; then
    exit 1
fi

exit 0
