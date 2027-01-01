#!/bin/bash
set -o pipefail

if (( $# != 3 )); then
    printf '%s\n' 'usage: solution.sh ROOT OLD NEW' >&2
    exit 1
fi

root=$1
old=$2
new=$3
if [[ -z $root || -z $old || ! -d $root ]]; then
    printf '%s\n' 'invalid root or empty OLD' >&2
    exit 1
fi

file=$root/notes.txt
if [[ ! -f $file ]]; then
    printf '%s\n' 'notes.txt is missing or not a regular file' >&2
    exit 1
fi

validate_utf8() {
    printf '%s' "$1" | iconv -f UTF-8 -t UTF-8 >/dev/null
}

validate_utf8 "$old" || exit 1
validate_utf8 "$new" || exit 1
iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null || exit 1

hex_of() {
    local value=$1 raw byte result=
    local -a bytes=()
    raw=$(printf '%s' "$value" | od -An -v -t x1) || return 1
    raw=${raw//$'\n'/ }
    read -r -a bytes <<< "$raw" || return 1
    for byte in "${bytes[@]}"; do
        result+=$byte
    done
    printf '%s' "$result"
}

oldhex=$(hex_of "$old") || exit 1
newhex=$(hex_of "$new") || exit 1
data=$(od -An -v -t x1 < "$file") || exit 1
data=${data//$'\n'/ }
# Compact od's whitespace-separated byte values into a byte-preserving hex string.
raw_data=$data
read -r -a data_bytes <<< "$raw_data" || exit 1
data=
for byte in "${data_bytes[@]}"; do
    data+=$byte
done

count=0
search=$data
while [[ $search == *"$oldhex"* ]]; do
    prefix=${search%%"$oldhex"*}
    ((count += 1))
    if (( count > 1 )); then
        break
    fi
    search=${search:$(( ${#prefix} + 2 ))}
done

if (( count != 1 )); then
    printf '%s\n' 'OLD must occur exactly once' >&2
    exit 1
fi

prefix=${data%%"$oldhex"*}
suffix=${data#*"$oldhex"}
result=$prefix$newhex$suffix

# Convert the hex byte stream to printf's unambiguous three-digit octal escapes.
escaped=
for (( i=0; i<${#result}; i+=2 )); do
    byte=${result:i:2}
    value=$((16#$byte))
    printf -v oct '\\%03o' "$value"
    escaped+=$oct
done

printf '%b' "$escaped" > "$file" || exit 1
exit 0
