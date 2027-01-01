#!/bin/zsh
emulate -L zsh
setopt no_unset

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

[[ $# -eq 1 ]] || fail 'usage: solution.zsh ROOT'
root=$1
[[ -n $root ]] || fail 'ROOT must not be empty'
if [[ $root != /* ]]; then
  root="./$root"
fi

list_path="$root/list.txt"
src_dir="$root/src"
out_dir="$root/out"

[[ -d $root && ! -L $root ]] || fail 'ROOT must be an existing directory and not a symbolic link'
[[ -f $list_path && ! -L $list_path ]] || fail 'list.txt must be a regular file and not a symbolic link'
[[ -d $src_dir && ! -L $src_dir ]] || fail 'src must be an existing directory and not a symbolic link'
[[ -d $out_dir && ! -L $out_dir ]] || fail 'out must be an existing directory and not a symbolic link'
[[ -r $list_path ]] || fail 'list.txt is not readable'
[[ -r $src_dir && -w $out_dir ]] || fail 'src must be readable and out must be writable'

# afdata validates UTF-8 and normalizes LF/CRLF while retaining line contents.
list_data=$(afdata text lines "$list_path" --raw) || fail 'could not read list.txt as UTF-8 lines'

typeset -a leaves
leaves=()
while IFS= read -r leaf || [[ -n $leaf ]]; do
  [[ -n $leaf ]] || continue
  [[ $leaf != . && $leaf != .. ]] || fail 'list.txt contains a forbidden dot filename'
  [[ $leaf != *'/'* && $leaf != *'\'* ]] || fail 'list.txt entries must be leaf filenames'

  for prior in "${leaves[@]}"; do
    [[ $leaf != "$prior" ]] || fail 'list.txt contains a repeated filename'
  done

  src_path="$src_dir/$leaf"
  dst_path="$out_dir/$leaf"
  [[ -f $src_path && ! -L $src_path ]] || fail "input is missing, not regular, or a symbolic link: $leaf"
  [[ -r $src_path ]] || fail "input is not readable: $leaf"
  [[ ! -e $dst_path && ! -L $dst_path ]] || fail "target already exists: $leaf"
  leaves+=("$leaf")
done <<< "$list_data"

# All validation is complete before the first copy.
for leaf in "${leaves[@]}"; do
  src_path="$src_dir/$leaf"
  dst_path="$out_dir/$leaf"
  afdata file copy "$src_path" "$dst_path" --verify-content --under "$root" >/dev/null || fail "copy failed: $leaf"
done

exit 0
