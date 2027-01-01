#!/bin/bash
# Usage: /bin/bash solution.sh ROOT OLD NEW
# Replaces OLD with NEW in ROOT/notice.txt only if OLD occurs exactly twice
# (literal, non-overlapping, left to right). Otherwise exits nonzero, unchanged.

die() {
    printf '%s\n' "error: $*" >&2
    exit 1
}

[[ $# -eq 3 ]] || die "usage: solution.sh ROOT OLD NEW"

root=$1
old=$2
new=$3

[[ -n $old ]] || die "OLD must be nonempty"
[[ -d $root ]] || die "ROOT is not a directory"

file=$root/notice.txt
[[ -f $file ]] || die "notice.txt is missing or not a regular file"

# Read bytes exactly; the sentinel 'x' protects trailing newlines from being stripped.
content=$(cat -- "$file" && printf x) || die "cannot read notice.txt"
content=${content%x}

# Count literal non-overlapping matches, left to right (stop once above 2).
count=0
out=""
rest=$content
while [[ $rest == *"$old"* ]]; do
    count=$((count + 1))
    (( count > 2 )) && break
    pre=${rest%%"$old"*}
    rest=${rest#*"$old"}
    out+="$pre$new"
done

(( count == 2 )) || die "expected exactly 2 matches, found $count"

out+=$rest

printf '%s' "$out" > "$file" || die "cannot write notice.txt"
exit 0
