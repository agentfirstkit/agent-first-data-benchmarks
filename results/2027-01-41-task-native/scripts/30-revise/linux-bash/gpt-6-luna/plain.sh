#!/bin/bash

# Replace one literal UTF-8 occurrence in ROOT/message.txt.

fail() {
    printf 'solution.sh: %s\n' "$1" >&2
    exit 1
}

if (( $# != 3 )); then
    fail 'usage: solution.sh ROOT OLD NEW'
fi

root=$1
old=$2
new=$3
[[ -n $root ]] || fail 'ROOT must not be empty'
[[ -n $old ]] || fail 'OLD must not be empty'

# Work bytewise while escaping literal arguments for GNU sed.
LC_ALL=C
export LC_ALL
set -o pipefail

file=$root/message.txt
[[ -d $root && ! -L $root ]] || fail 'ROOT must be a directory, not a link'
[[ -f $file && ! -L $file ]] || fail 'ROOT/message.txt must be a regular file, not a link'

if ! printf '%s' "$old" | iconv -f UTF-8 -t UTF-8 >/dev/null; then
    fail 'OLD is not valid UTF-8'
fi
if ! printf '%s' "$new" | iconv -f UTF-8 -t UTF-8 >/dev/null; then
    fail 'NEW is not valid UTF-8'
fi
if ! iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null; then
    fail 'message.txt is not valid UTF-8'
fi

# Escape for a BRE using | as the sed delimiter. GNU sed's \n denotes LF.
regex=
for ((i = 0; i < ${#old}; i++)); do
    c=${old:i:1}
    case $c in
        $'\n') regex+='\n' ;;
        '\'|'.'|'['|'*'|'^'|'$'|'|') regex+="\\$c" ;;
        *) regex+=$c ;;
    esac
done

replacement=
for ((i = 0; i < ${#new}; i++)); do
    c=${new:i:1}
    case $c in
        $'\n') replacement+='\n' ;;
        '\') replacement+='\\' ;;
        '&'|'|') replacement+="\\$c" ;;
        *) replacement+=$c ;;
    esac
done

# Insert one NUL marker after each nonoverlapping match, then compare NUL
# counts. OLD cannot contain NUL, so original NULs remain an exact baseline.
if ! original_nuls=$(tr -cd '\000' < "$file" | wc -c); then
    fail 'could not count bytes in message.txt'
fi
if ! marked_nuls=$(sed -z "s|$regex|&\\x00|g" < "$file" | tr -cd '\000' | wc -c); then
    fail 'could not count matches in message.txt'
fi
matches=$((marked_nuls - original_nuls))
(( matches == 1 )) || fail 'OLD must occur exactly once in message.txt'

# Create a unique temporary sibling without clobbering any existing path.
tmp=
cleanup() {
    local status=$?
    trap - EXIT
    if [[ -n $tmp ]] && ! rm -f -- "$tmp"; then
        printf 'solution.sh: could not remove temporary file\n' >&2
        status=1
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

i=0
while :; do
    candidate=$root/.message.txt.tmp.$$.$i
    if [[ -e $candidate || -L $candidate ]]; then
        ((i += 1))
        continue
    fi
    if ( set -o noclobber; : > "$candidate" ) 2>/dev/null; then
        tmp=$candidate
        break
    fi
    fail 'could not create a temporary file in ROOT'
done

if ! sed -z "s|$regex|$replacement|g" < "$file" > "$tmp"; then
    fail 'could not create the updated message.txt'
fi
if ! chmod --reference="$file" -- "$tmp"; then
    fail 'could not preserve message.txt permissions'
fi
if ! mv -f -- "$tmp" "$file"; then
    fail 'could not replace message.txt'
fi
tmp=
exit 0
