#!/bin/zsh -f
emulate -L zsh
export LC_ALL=C

fail() {
    print -ru2 -- "error: $1"
    exit 1
}

if (( $# != 3 )); then
    fail "expected arguments: ROOT OLD NEW"
fi

root_dir=$1
old_str=$2
new_str=$3

if [[ -z "$old_str" ]]; then
    fail "OLD must be nonempty"
fi

if [[ "$old_str" == *$'\n'* || "$old_str" == *$'\r'* ||
      "$new_str" == *$'\n'* || "$new_str" == *$'\r'* ]]; then
    fail "OLD and NEW must be single-line strings"
fi

if [[ -z "$root_dir" || ! -d "$root_dir" || -L "$root_dir" ]]; then
    fail "ROOT must be a directory"
fi

target_file="$root_dir/notice.txt"

if [[ -L "$target_file" || ! -f "$target_file" ]]; then
    fail "notice.txt must be a regular file"
fi

if [[ ! -r "$target_file" || ! -w "$target_file" ]]; then
    fail "notice.txt must be readable and writable"
fi

content=
IFS= read -r -d '' content < "$target_file"
read_status=$?
if (( read_status != 0 && read_status != 1 )); then
    fail "could not read notice.txt"
fi

result=
rest=$content
count=0

while [[ "$rest" == *"$old_str"* ]]; do
    prefix=${rest%%"$old_str"*}
    rest=${rest#*"$old_str"}
    (( count += 1 ))
    if (( count > 2 )); then
        fail "notice.txt does not contain exactly two matches"
    fi
    result+="$prefix$new_str"
done

result+="$rest"

if (( count != 2 )); then
    fail "notice.txt does not contain exactly two matches"
fi

if ! print -rn -- "$result" > "$target_file"; then
    fail "could not write notice.txt"
fi

exit 0
