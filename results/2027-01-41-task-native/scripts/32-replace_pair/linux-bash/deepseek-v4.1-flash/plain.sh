#!/usr/bin/env bash
LC_ALL=C

if (( $# != 3 )); then
    printf '%s\n' "usage: solution.sh ROOT OLD NEW" >&2
    exit 1
fi

root=$1
old=$2
new=$3

if [[ -z $old ]]; then
    printf '%s\n' "OLD must be nonempty" >&2
    exit 1
fi

if [[ $old == *$'\n'* || $old == *$'\r'* || $new == *$'\n'* || $new == *$'\r'* ]]; then
    printf '%s\n' "OLD and NEW must be single-line" >&2
    exit 1
fi

if [[ -L $root || ! -d $root ]]; then
    printf '%s\n' "ROOT must be a directory" >&2
    exit 1
fi

file="$root/notice.txt"

if [[ -L $file || ! -f $file || ! -r $file || ! -w $file ]]; then
    printf '%s\n' "notice.txt must be a readable, writable regular file" >&2
    exit 1
fi

IFS= read -r -d '' content < "$file"
read_status=$?
if (( read_status != 1 )); then
    printf '%s\n' "failed to read notice.txt" >&2
    exit 1
fi

rest=$content
result=
count=0

while [[ $rest == *"$old"* ]]; do
    prefix=${rest%%"$old"*}
    rest=${rest#*"$old"}
    result+="${prefix}"
    count=$((count + 1))
    if (( count > 2 )); then
        printf '%s\n' "more than two matches" >&2
        exit 1
    fi
    result+="${new}"
done

if (( count != 2 )); then
    printf '%s\n' "expected exactly two matches" >&2
    exit 1
fi

result+="${rest}"

printf '%s' "$result" > "$file"
write_status=$?
if (( write_status != 0 )); then
    printf '%s\n' "failed to write notice.txt" >&2
    exit 1
fi

exit 0
