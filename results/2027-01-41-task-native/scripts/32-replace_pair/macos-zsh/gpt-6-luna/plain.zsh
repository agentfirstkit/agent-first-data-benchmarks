#!/bin/zsh

# Replace OLD with NEW exactly twice in ROOT/notice.txt, without changing
# the file until all input and match-count validation has succeeded.

export LC_ALL=C

fail() {
  print -u2 -r -- "solution.zsh: $1" || :
  exit 1
}

if (( $# != 3 )); then
  fail "expected ROOT OLD NEW"
fi

root_arg=$1
old=$2
new=$3

[[ -n $root_arg ]] || fail "ROOT must not be empty"
[[ -n $old ]] || fail "OLD must not be empty"
[[ $old != *$'\n'* && $old != *$'\r'* ]] || fail "OLD must be a single-line string"
[[ $new != *$'\n'* && $new != *$'\r'* ]] || fail "NEW must be a single-line string"

if [[ $root_arg == /* ]]; then
  root_path=$root_arg
else
  root_path=$PWD/$root_arg
fi
while [[ $root_path == */ && $root_path != / ]]; do
  root_path=${root_path%/}
done

[[ -d $root_path && ! -L $root_path ]] || fail "ROOT must be a directory"
target_file=$root_path/notice.txt
[[ -f $target_file && ! -L $target_file ]] || fail "notice.txt must be a regular file"
[[ -r $target_file ]] || fail "notice.txt must be readable"

# The file is guaranteed to contain no NUL. An empty read delimiter therefore
# reads through EOF; zsh returns 1 at EOF while retaining all bytes read.
IFS= read -r -d '' file_content < "$target_file"
read_rc=$?
(( read_rc == 1 )) || fail "could not read notice.txt"

old_len=${#old}
content_len=${#file_content}
count=0
index=1
result=

while (( index <= content_len )); do
  if [[ ${file_content[$index,$((index + old_len - 1))]} == "$old" ]]; then
    (( count += 1 ))
    result+=$new
    (( index += old_len ))
  else
    result+=${file_content[$index,$index]}
    (( index += 1 ))
  fi
done

(( count == 2 )) || fail "expected exactly two non-overlapping matches in notice.txt; found $count"

tmp_file=
cleanup() {
  if [[ -n $tmp_file && -e $tmp_file ]]; then
    rm -f "$tmp_file" || print -u2 -r -- "solution.zsh: could not remove temporary file"
  fi
}
trap cleanup EXIT

# Use a sibling temporary file so the final rename stays on the same volume.
tmp_file=$(mktemp "$root_path/.notice.txt.XXXXXXXXXX")
mktemp_rc=$?
(( mktemp_rc == 0 )) || fail "could not create a temporary file"
[[ -f $tmp_file && ! -L $tmp_file ]] || fail "mktemp did not create a regular file"

cp -p "$target_file" "$tmp_file"
cp_rc=$?
(( cp_rc == 0 )) || fail "could not preserve notice.txt metadata"

print -rn -- "$result" > "$tmp_file"
write_rc=$?
(( write_rc == 0 )) || fail "could not write the updated notice.txt"

mv -f "$tmp_file" "$target_file"
mv_rc=$?
(( mv_rc == 0 )) || fail "could not replace notice.txt"
tmp_file=

exit 0
