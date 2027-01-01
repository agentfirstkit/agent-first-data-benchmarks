#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT OLD NEW
# Replaces exactly one nonoverlapping occurrence of the literal OLD with the
# literal NEW in ROOT/message.txt. All other bytes are preserved.

export LC_ALL=C

tmp=""
cleanup() {
  if [[ -n $tmp && -e $tmp ]]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

die() {
  print -r -- "solution.zsh: error: $*" >&2
  exit 1
}

# valid_utf8_string STRING: succeeds if STRING is well-formed UTF-8.
valid_utf8_string() {
  printf '%s' "$1" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || return 1
  # iconv accepts code points above U+10FFFF on this platform; reject them.
  printf '%s' "$1" | grep -aq $'\xf4[\x90-\xbf]' && return 1
  return 0
}

# valid_utf8_file FILE: succeeds if FILE is well-formed UTF-8.
valid_utf8_file() {
  iconv -f UTF-8 -t UTF-8 < "$1" >/dev/null 2>&1 || return 1
  grep -aq $'\xf4[\x90-\xbf]' < "$1" && return 1
  return 0
}

if (( $# != 3 )); then
  die "usage: solution.zsh ROOT OLD NEW"
fi

root=$1
old=$2
new=$3

[[ -n $old ]] || die "OLD must be nonempty"

[[ -d $root && ! -L $root ]] || die "ROOT is not a real directory"
[[ -w $root ]] || die "ROOT is not writable"

target=$root/message.txt
[[ -f $target && ! -L $target ]] || die "message.txt is not a regular file"
[[ -r $target && -w $target ]] || die "message.txt is not readable and writable"

valid_utf8_string "$old" || die "OLD is not valid UTF-8"
valid_utf8_string "$new" || die "NEW is not valid UTF-8"
valid_utf8_file "$target" || die "message.txt is not valid UTF-8"

orig_size=$(wc -c < "$target")
st=$?
(( st == 0 )) || die "cannot stat message.txt"
orig_size=${orig_size//[[:space:]]/}

nul_out=$(tr -cd '\000' < "$target" | wc -c)
st=$?
(( st == 0 )) || die "cannot scan message.txt"
nuls=${nul_out//[[:space:]]/}

# OLD never contains NUL (arguments cannot), so no match spans a NUL byte.
# Split the file on NUL bytes into segments and process each one.
exec {fd}< "$target" || die "cannot open message.txt"
segs=()
for (( i = 0; i <= nuls; i++ )); do
  seg=""
  # The status is nonzero only for the final unterminated segment; the
  # data is still assigned, so ignore it.
  IFS= read -r -d '' -u $fd seg
  segs+=( "$seg" )
done
exec {fd}<&-

count=0
for seg in "${segs[@]}"; do
  s=$seg
  while [[ $s == *"$old"* ]]; do
    count=$(( count + 1 ))
    s=${s#*"$old"}
  done
done

if (( count != 1 )); then
  die "expected exactly one match of OLD in message.txt, found $count"
fi

for (( i = 1; i <= ${#segs[@]}; i++ )); do
  seg=${segs[i]}
  if [[ $seg == *"$old"* ]]; then
    segs[i]=${seg%%"$old"*}$new${seg#*"$old"}
    break
  fi
done

tmp=$(mktemp "$root/.message.txt.XXXXXX") || die "cannot create temporary file"
[[ -n $tmp && -f $tmp ]] || die "cannot create temporary file"

{
  for (( i = 1; i <= ${#segs[@]}; i++ )); do
    if (( i > 1 )); then
      printf '\000'
    fi
    print -rn -- "${segs[i]}"
  done
} > "$tmp"
st=$?
(( st == 0 )) || die "cannot write temporary file"

new_size=$(wc -c < "$tmp")
st=$?
(( st == 0 )) || die "cannot stat temporary file"
new_size=${new_size//[[:space:]]/}

expected_size=$(( orig_size - ${#old} + ${#new} ))
(( new_size == expected_size )) || die "internal size check failed"

cat -- "$tmp" >| "$target"
st=$?
(( st == 0 )) || die "cannot update message.txt"

rm -f -- "$tmp" || die "cannot remove temporary file"
tmp=""

exit 0
