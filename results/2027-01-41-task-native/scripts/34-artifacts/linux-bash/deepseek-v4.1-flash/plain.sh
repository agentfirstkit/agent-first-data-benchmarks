#!/bin/bash

fail() {
    printf '%s\n' "invalid input" >&2
    exit 1
}

if [ "$#" -ne 1 ]; then
    fail
fi

root=$1
if [ -z "$root" ]; then
    fail
fi

# Remove trailing slashes (except for the root directory itself) for type checks.
root_clean=$root
while [ "${#root_clean}" -gt 1 ] && [ "${root_clean%/}" != "$root_clean" ]; do
    root_clean=${root_clean%/}
done

case $root_clean in
    /*) root_path=$root_clean ;;
    *)  root_path="./$root_clean" ;;
esac

if [ -L "$root_path" ] || [ ! -d "$root_path" ]; then
    fail
fi

build_path="$root_path/build"
stage_path="$root_path/stage"

if [ -L "$build_path" ] || [ ! -d "$build_path" ]; then
    fail
fi
if [ -L "$stage_path" ] || [ ! -d "$stage_path" ]; then
    fail
fi

shopt -s dotglob nullglob

zips=()

walk_build() {
    local dir=$1
    local entry
    local base
    local -a entries

    if [ ! -r "$dir" ] || [ ! -x "$dir" ]; then
        fail
    fi

    entries=("$dir"/*)
    for entry in "${entries[@]}"; do
        if [ -L "$entry" ]; then
            fail
        elif [ -d "$entry" ]; then
            walk_build "$entry"
        elif [ -f "$entry" ]; then
            base=${entry##*/}
            case $base in
                *.zip) zips+=("$entry") ;;
            esac
        else
            fail
        fi
    done
}

walk_build "$build_path"

if [ "${#zips[@]}" -ne 2 ]; then
    fail
fi

src0=${zips[0]}
src1=${zips[1]}
base0=${src0##*/}
base1=${src1##*/}

if [ "$base0" = "$base1" ]; then
    fail
fi

dst0="$stage_path/$base0"
dst1="$stage_path/$base1"

if [ -e "$dst0" ] || [ -L "$dst0" ]; then
    fail
fi
if [ -e "$dst1" ] || [ -L "$dst1" ]; then
    fail
fi

if [ ! -r "$src0" ] || [ ! -r "$src1" ]; then
    fail
fi
if [ ! -w "$stage_path" ] || [ ! -x "$stage_path" ]; then
    fail
fi

if cp -- "$src0" "$dst0"; then
    :
else
    rm -f -- "$dst0" >/dev/null 2>&1
    exit 1
fi

if cp -- "$src1" "$dst1"; then
    :
else
    rm -f -- "$dst1" >/dev/null 2>&1
    rm -f -- "$dst0" >/dev/null 2>&1
    exit 1
fi

exit 0
