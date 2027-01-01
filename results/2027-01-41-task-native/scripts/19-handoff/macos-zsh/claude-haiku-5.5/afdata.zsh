#!/bin/zsh -f
# Stage a handoff pair (payload.bin, receipt.txt) from fast/ or slow/ into ROOT/out/.
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# All reads and checks run first; nothing is written until every precondition holds.

die() {
  print -ru2 -- "solution.zsh: $1"
  exit 1
}

# regular FILE: a regular file that is not a link
regular() {
  [[ -f $1 && ! -L $1 ]]
}

# json_obj FILE: valid JSON whose top-level value is an object
json_obj() {
  local t
  t=$(afdata type "$1" --input-format json --raw) || return 1
  [[ $t == object ]]
}

# json_bool FILE PATH: sets REPLY to true or false; fails unless the value is a boolean
json_bool() {
  local t
  t=$(afdata type "$1" "$2" --input-format json --raw) || return 1
  [[ $t == boolean ]] || return 1
  REPLY=$(afdata bool equals "$1" "$2" --input-format json --equals-json true --raw) || return 1
  [[ $REPLY == true || $REPLY == false ]]
}

# json_str_is FILE PATH VALUE: true only for an exact string equal to VALUE
json_str_is() {
  local t r
  t=$(afdata type "$1" "$2" --input-format json --raw) || return 1
  [[ $t == string ]] || return 1
  r=$(afdata bool equals "$1" "$2" --input-format json --equals-text "$3" --raw) || return 1
  [[ $r == true ]]
}

[[ $# -ge 1 ]] || die "usage: solution.zsh ROOT"
root=$1
[[ -d $root && ! -L $root ]] || die "ROOT is not a directory"

# request.json
req=$root/request.json
regular "$req" || die "request.json is not a regular file"
json_obj "$req" || die "request.json is not a valid object"
json_bool "$req" /send || die "send must be a boolean"
if [[ $REPLY == false ]]; then
  exit 0
fi

lane=""
if json_str_is "$req" /lane fast; then
  lane=fast
elif json_str_is "$req" /lane slow; then
  lane=slow
else
  die "lane must be exactly \"fast\" or \"slow\""
fi

# approval.json, fast lane only
if [[ $lane == fast ]]; then
  ap=$root/approval.json
  regular "$ap" || die "approval.json is not a regular file"
  json_obj "$ap" || die "approval.json is not a valid object"
  json_bool "$ap" /approved || die "approved must be a boolean"
  [[ $REPLY == true ]] || die "fast request is not approved"
fi

# selected lane directory and its info.json
dir=$root/$lane
[[ -d $dir && ! -L $dir ]] || die "$lane is not a directory"
info=$dir/info.json
regular "$info" || die "info.json is not a regular file"
json_obj "$info" || die "info.json is not a valid object"
json_bool "$info" /ready || die "ready must be a boolean"
[[ $REPLY == true ]] || die "$lane is not ready"

# sources
src1=$dir/payload.bin
src2=$dir/receipt.txt
regular "$src1" || die "payload.bin is not a regular file"
regular "$src2" || die "receipt.txt is not a regular file"

# destination
out=$root/out
[[ -d $out && ! -L $out ]] || die "out/ does not exist"
dst1=$out/payload.bin
dst2=$out/receipt.txt
[[ ! -e $dst1 && ! -L $dst1 ]] || die "out/payload.bin already exists"
[[ ! -e $dst2 && ! -L $dst2 ]] || die "out/receipt.txt already exists"

# write phase
afdata file copy "$src1" "$dst1" --under "$root" --verify-content >/dev/null || die "copy of payload.bin failed"
if ! afdata file copy "$src2" "$dst2" --under "$root" --verify-content >/dev/null; then
  rm -f -- "$dst1"
  die "copy of receipt.txt failed"
fi
exit 0
