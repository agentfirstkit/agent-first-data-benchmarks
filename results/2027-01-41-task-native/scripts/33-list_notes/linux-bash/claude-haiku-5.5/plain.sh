#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Writes ROOT/index.json: JSON array of regular, non-link *.md names directly in ROOT/notes/,
# sorted by UTF-8 bytes. Fails without touching the old index on invalid input.

LC_ALL=C
export LC_ALL
shopt -s dotglob nullglob

if [ "$#" -lt 1 ]; then
    printf '%s\n' 'usage: solution.sh ROOT' >&2
    exit 2
fi

root=$1

if [ ! -d "$root" ] || [ -L "$root" ]; then
    printf '%s\n' 'error: ROOT is not a directory' >&2
    exit 1
fi

notes="$root/notes"
if [ ! -d "$notes" ] || [ -L "$notes" ]; then
    printf '%s\n' 'error: notes/ is missing or not a directory' >&2
    exit 1
fi

# Glob results are sorted by strcmp under LC_ALL=C (byte order).
files=( "$notes/"*.md )
names=()
for f in "${files[@]}"; do
    if [ -f "$f" ] && [ ! -L "$f" ]; then
        names+=( "${f##*/}" )
    fi
done

json='['
sep=''
for n in "${names[@]}"; do
    s=$n
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\t'/\\t}
    s=${s//$'\n'/\\n}
    s=${s//$'\r'/\\r}
    json+="$sep\"$s\""
    sep=','
done
json+=']'

tmp=$(mktemp "$root/.index.json.XXXXXX") || {
    printf '%s\n' 'error: cannot create temporary file' >&2
    exit 1
}
trap 'rm -f -- "$tmp"' EXIT

if ! printf '%s\n' "$json" > "$tmp"; then
    printf '%s\n' 'error: write failed' >&2
    exit 1
fi
if ! mv -f -- "$tmp" "$root/index.json"; then
    printf '%s\n' 'error: replace failed' >&2
    exit 1
fi
trap - EXIT
exit 0
