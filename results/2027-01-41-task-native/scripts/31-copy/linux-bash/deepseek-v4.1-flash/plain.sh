set -euo pipefail

fail() {
    printf 'error: %s\n' "$1" >&2
    exit 1
}

if [[ $# -ne 1 ]]; then
    fail "usage: solution.sh ROOT"
fi

root=$1
[[ -n $root ]] || fail "empty root"

# Remove trailing slashes without turning "/" into an empty path.
while [[ $root == */ && $root != / ]]; do
    root=${root%/}
done

[[ -e $root ]] || fail "root does not exist"
[[ ! -L $root ]] || fail "root is a symbolic link"
[[ -d $root ]] || fail "root is not a directory"

list_path="$root/list.txt"
src_dir="$root/src"
out_dir="$root/out"

[[ -e $list_path ]] || fail "list.txt does not exist"
[[ ! -L $list_path ]] || fail "list.txt is a symbolic link"
[[ -f $list_path ]] || fail "list.txt is not a regular file"
[[ -r $list_path ]] || fail "list.txt is not readable"

[[ -e $src_dir ]] || fail "src does not exist"
[[ ! -L $src_dir ]] || fail "src is a symbolic link"
[[ -d $src_dir ]] || fail "src is not a directory"
[[ -r $src_dir && -x $src_dir ]] || fail "src is not accessible"

[[ -e $out_dir ]] || fail "out does not exist"
[[ ! -L $out_dir ]] || fail "out is a symbolic link"
[[ -d $out_dir ]] || fail "out is not a directory"
[[ -w $out_dir && -x $out_dir ]] || fail "out is not writable"

# Validate the encoding and reject NUL bytes before interpreting lines.
if ! iconv -f UTF-8 -t UTF-8 -- "$list_path" >/dev/null 2>&1; then
    fail "list.txt is not valid UTF-8"
fi
if ! tr -d '\000' < "$list_path" | cmp -s -- - "$list_path"; then
    fail "list.txt contains a NUL byte"
fi

names=()
declare -A seen=()
while IFS= read -r line || [[ -n $line ]]; do
    # A CR immediately before the LF is part of a CRLF line ending.
    if [[ $line == *$'\r' ]]; then
        line=${line%$'\r'}
    fi

    [[ -n $line ]] || continue

    if [[ $line == "." || $line == ".." ]]; then
        fail "invalid filename: . or .."
    fi
    if [[ $line == */* || $line == *\\* ]]; then
        fail "invalid filename: contains a slash or backslash"
    fi
    if [[ ${seen["$line"]+x} ]]; then
        fail "duplicate filename in list"
    fi

    seen["$line"]=1
    names+=("$line")
done < "$list_path"

# Validate every source and target before creating or changing anything.
for name in "${names[@]}"; do
    source_path="$src_dir/$name"
    target_path="$out_dir/$name"

    [[ ! -L $source_path ]] || fail "source is a symbolic link"
    [[ -f $source_path ]] || fail "source is missing or not a regular file"
    [[ -r $source_path ]] || fail "source is not readable"

    if [[ -e $target_path || -L $target_path ]]; then
        fail "target already exists"
    fi
done

for name in "${names[@]}"; do
    cp -- "$src_dir/$name" "$out_dir/$name" || fail "copy failed"
done

exit 0
