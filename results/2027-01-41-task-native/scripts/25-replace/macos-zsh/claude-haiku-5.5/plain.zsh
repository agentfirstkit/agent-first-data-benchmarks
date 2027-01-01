#!/bin/zsh -f
# Usage: solution.zsh ROOT OLD NEW
# Replaces exactly one occurrence of the nonempty literal OLD with NEW in
# ROOT/notes.txt. The file must be valid UTF-8. Nothing is changed on error.

emulate -L zsh
setopt no_unset

typeset -g tmp_file=""
cleanup() {
  if [[ -n "$tmp_file" && -e "$tmp_file" ]]; then
    rm -f -- "$tmp_file"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

fail() {
  print -r -- "error: $*" >&2
  exit 1
}

if (( $# != 3 )); then
  print -r -- "usage: solution.zsh ROOT OLD NEW" >&2
  exit 2
fi

root=$1
old=$2
new=$3

# Byte-wise handling: literal matching and length arithmetic in the C locale.
export LC_ALL=C

[[ -n "$old" ]] || fail "OLD must be nonempty"
[[ -d "$root" && ! -L "$root" ]] || fail "ROOT is not a real directory"

file="$root/notes.txt"
[[ -e "$file" || -L "$file" ]] || fail "notes.txt is missing"
[[ -f "$file" && ! -L "$file" ]] || fail "notes.txt is not a regular file"
[[ -r "$file" && -w "$file" ]] || fail "notes.txt is not readable and writable"

# UTF-8 validation: iconv rejects overlong and surrogate forms; out-of-range
# code points (above U+10FFFF) are rejected by the explicit byte checks below.
iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null 2>&1
rc=$?
(( rc == 0 )) || fail "notes.txt is not valid UTF-8"

bad_pat=$'\xf4[\x90-\xbf]|[\xf5-\xff]|\xed[\xa0-\xbf]|\xe0[\x80-\x9f]|\xf0[\x80-\x8f]'
grep -aEq -- "$bad_pat" < "$file"
rc=$?
(( rc == 1 )) || fail "notes.txt is not valid UTF-8"

# Read the file as bytes. NUL bytes cannot be held in zsh strings, so map them
# to 0xFF, which never occurs in valid UTF-8, and map back when writing.
raw=$(tr '\000' '\377' < "$file"; print -n x)
rc=$?
(( rc == 0 )) || fail "cannot read notes.txt"
content=${raw%x}

# Count occurrences, including overlapping ones, and remember the first.
count=0
rest=$content
first_pos=-1
base=0
while [[ "$rest" == *"$old"* ]]; do
  before=${rest%%"$old"*}
  pos=$(( base + ${#before} ))
  (( count == 0 )) && first_pos=$pos
  count=$(( count + 1 ))
  (( count > 1 )) && break
  rest=${rest:$(( ${#before} + 1 ))}
  base=$(( pos + 1 ))
done

if (( count == 0 )); then
  fail "OLD not found in notes.txt"
elif (( count > 1 )); then
  fail "OLD matches multiple times in notes.txt"
fi

prefix=${content:0:$first_pos}
suffix=${content:$(( first_pos + ${#old} ))}
result="${prefix}${new}${suffix}"

tmp_file=$(mktemp "$root/.notes.txt.XXXXXX") || fail "cannot create temporary file"
print -n -- "$result" | tr '\377' '\000' > "$tmp_file"
rc=$?
(( rc == 0 )) || fail "cannot write temporary file"

cat -- "$tmp_file" > "$file"
rc=$?
(( rc == 0 )) || fail "cannot write notes.txt"

exit 0
