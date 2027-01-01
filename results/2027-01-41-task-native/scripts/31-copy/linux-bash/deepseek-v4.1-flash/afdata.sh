#!/bin/bash

if [ "$#" -lt 1 ]; then
    exit 1
fi

root=$1
list="$root/list.txt"
src="$root/src"
out="$root/out"

# Validate the top-level inputs and paths before reading or changing anything.
if [ ! -d "$root" ] || [ -L "$root" ]; then
    exit 1
fi
if [ ! -d "$src" ] || [ -L "$src" ]; then
    exit 1
fi
if [ ! -d "$out" ] || [ -L "$out" ]; then
    exit 1
fi
if [ ! -f "$list" ] || [ -L "$list" ]; then
    exit 1
fi

# Read and normalize the list as UTF-8 lines (LF or CRLF, including an
# unterminated final line) without stripping whitespace from entries.
lines=$(afdata text lines "$list" --raw) || exit 1

declare -A seen=()
while IFS= read -r entry; do
    # Empty lines are ignored. Whitespace-only lines remain filenames.
    if [ -z "$entry" ]; then
        continue
    fi

    # Reject dot entries, path separators, and backslashes.
    case "$entry" in
        .|..)
            exit 1
            ;;
    esac
    if [[ "$entry" == */* || "$entry" == *\\* ]]; then
        exit 1
    fi

    # Reject repeated names.
    if [[ -n "${seen[$entry]+x}" ]]; then
        exit 1
    fi
    seen["$entry"]=1

    # Source must be an existing regular file, not a link.
    if [ -L "$src/$entry" ] || [ ! -f "$src/$entry" ]; then
        exit 1
    fi

    # The destination must not already exist.
    if [ -e "$out/$entry" ] || [ -L "$out/$entry" ]; then
        exit 1
    fi
done <<< "$lines"

# All checks passed: perform the copy only after full preflight validation.
if ! afdata file stage \
    --destination "$out" \
    --root "$src" \
    --from-lines "$list" \
    --leaf-only \
    --skip-empty >/dev/null; then
    exit 1
fi

exit 0
