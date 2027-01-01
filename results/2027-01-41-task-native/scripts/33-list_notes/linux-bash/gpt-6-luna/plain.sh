#!/bin/bash

# Build ROOT/index.json from the regular Markdown files directly in ROOT/notes.

if (( $# != 1 )); then
    exit 1
fi

root=$1
if [[ -z $root ]]; then
    exit 1
fi
case $root in
    /*) ;;
    *) root=./$root ;;
esac

notes=$root/notes
target=$root/index.json
[[ -d $root && ! -L $root ]] || exit 1
[[ -d $notes && ! -L $notes ]] || exit 1
if [[ -e $target || -L $target ]]; then
    [[ -f $target && ! -L $target ]] || exit 1
fi

# C locale makes both sorting and Bash substring operations byte-oriented.
export LC_ALL=C
raw=
sorted=
out=
cleanup() {
    [[ -z $raw ]] || rm -f -- "$raw"
    [[ -z $sorted ]] || rm -f -- "$sorted"
    [[ -z $out ]] || rm -f -- "$out"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

raw=$(mktemp "$root/.index.json.raw.XXXXXX") || exit 1
find "$notes" -mindepth 1 -maxdepth 1 -type f -name '*.md' -print0 > "$raw" || exit 1

sorted=$(mktemp "$root/.index.json.sorted.XXXXXX") || exit 1
sort -z -- "$raw" > "$sorted" || exit 1

out=$(mktemp "$root/.index.json.new.XXXXXX") || exit 1
{
    printf '[' || exit 1
    first=1
    while IFS= read -r -d '' path; do
        name=${path#"$notes"/}
        if (( first )); then
            first=0
        else
            printf ',' || exit 1
        fi
        printf '"' || exit 1
        for (( i=0; i<${#name}; i++ )); do
            ch=${name:i:1}
            case $ch in
                '"') printf '\\"' || exit 1 ;;
                '\') printf '\\\\' || exit 1 ;;
                $'\t') printf '\\t' || exit 1 ;;
                $'\n') printf '\\n' || exit 1 ;;
                *) printf '%s' "$ch" || exit 1 ;;
            esac
        done
        printf '"' || exit 1
    done < "$sorted"
    printf ']\n' || exit 1
} > "$out" || exit 1

mv -fT -- "$out" "$target" || exit 1
out=
exit 0
