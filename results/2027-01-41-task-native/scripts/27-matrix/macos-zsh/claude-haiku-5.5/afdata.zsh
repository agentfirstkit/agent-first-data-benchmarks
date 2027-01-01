#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Changes jobs.test.strategy.matrix.retry in ROOT/build.yaml from integer 2 to 3.
# All other bytes are preserved. Invalid input leaves every file unchanged.

emulate -L zsh

tmp=""

fail() {
  print -r -- "error: $*" >&2
  exit 1
}

cleanup() {
  if [[ -n $tmp ]]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

(( $# == 1 )) || fail "usage: solution.zsh ROOT"
root=$1
[[ -n $root ]] || fail "ROOT is empty"
if [[ $root == -* ]]; then
  root="./$root"
fi
[[ ! -L $root && -d $root ]] || fail "ROOT must be a real directory"

f="$root/build.yaml"
KEY_PATH=/jobs/test/strategy/matrix/retry
[[ ! -L $f && -f $f && -r $f ]] || fail "build.yaml must be a readable regular file"
[[ -s $f ]] || fail "build.yaml is empty"

# Byte-level sanity: no NUL bytes, valid UTF-8.
LC_ALL=C tr -d '\000' < "$f" | LC_ALL=C cmp -s - "$f"
(( $? == 0 )) || fail "build.yaml contains NUL bytes"
iconv -f UTF-8 -t UTF-8 < "$f" > /dev/null 2>&1 || fail "build.yaml is not valid UTF-8"

# Document-level validation through afdata: parses, root is a mapping,
# and the target is exactly integer 2.
afdata get "$f" --input-format yaml > /dev/null 2>&1 || fail "build.yaml does not parse"
afdata read "$f" --input-format yaml --require-source-type object --raw > /dev/null 2>&1 || fail "root is not a mapping"
old_text=$(afdata read "$f" --input-format yaml "$KEY_PATH" --require-source-type integer --raw --to text) \
  || fail "retry is missing or not an integer"
[[ $old_text == 2 ]] || fail "retry is not 2"
eq=$(afdata bool equals "$f" --input-format yaml "$KEY_PATH" --equals-json 2 --raw) || fail "equality check failed"
[[ $eq == true ]] || fail "retry is not 2"

# Strict structural scan: block mapping with simple keys, scalar values,
# optional comments. Locates the single line that defines the target path.
typeset -a stk_ind stk_key stk_val
typeset -A seen
stk_ind=()
stk_key=()
stk_val=()
seen=()
ln=0
target_count=0
target_line=0
target_body=""
line=""
body=""
key=""
value=""
keypath=""
n=0
hasval=0
st=0
while true; do
  IFS= read -r line
  st=$?
  if (( st != 0 )) && [[ -z $line ]]; then
    break
  fi
  ln=$((ln + 1))
  body=$line
  if [[ $line == *$'\r' ]]; then
    body=${line%$'\r'}
  fi
  if [[ $body =~ '^ *$' ]]; then
    continue
  fi
  if [[ $body =~ '^ *#' ]]; then
    continue
  fi
  if [[ ! $body =~ '^( *)([A-Za-z0-9_.-]+):( +(.*))?$' ]]; then
    fail "line $ln: unsupported syntax"
  fi
  n=${#match[1]}
  key=${match[2]}
  value=${match[4]}
  value=${value## }
  hasval=1
  if [[ -z $value || ${value[1]} == '#' ]]; then
    hasval=0
  fi
  case ${value[1]} in
    '|'|'>'|'&'|'*'|'!'|'{'|'['|'%'|'@'|'`')
      fail "line $ln: unsupported value (alias, tag, flow or block scalar)" ;;
  esac
  while (( ${#stk_ind[@]} > 0 && stk_ind[-1] >= n )); do
    stk_ind[-1]=()
    stk_key[-1]=()
    stk_val[-1]=()
  done
  if (( ${#stk_ind[@]} == 0 )); then
    (( n == 0 )) || fail "line $ln: unexpected indentation"
    keypath=$key
  else
    (( stk_val[-1] == 0 )) || fail "line $ln: mapping nested under scalar"
    parts=("${stk_key[@]}" "$key")
    keypath=${(j:/:)parts}
  fi
  [[ -z ${seen[$keypath]} ]] || fail "line $ln: duplicate key $keypath"
  seen[$keypath]=1
  if [[ $keypath == jobs/test/strategy/matrix/retry ]]; then
    target_count=$((target_count + 1))
    target_line=$ln
    target_body=$body
  fi
  stk_ind+=($n)
  stk_key+=("$key")
  stk_val+=($hasval)
done < "$f"

(( st == 0 || st == 1 )) || fail "read failed"
(( ${#seen[@]} > 0 )) || fail "build.yaml has no mapping keys"
(( target_count == 1 )) || fail "target key must occur exactly once"
[[ $target_body =~ '^( *retry: +)2( +#.*| *)?$' ]] || fail "target line is not a plain retry: 2"
prefix=${match[1]}
old="${prefix}2"
new="${prefix}3"

# Stage the change in a temporary copy inside ROOT with the original mode.
tmp=$(mktemp "$root/.build.yaml.XXXXXX") || fail "cannot create temporary file"
cp -p -- "$f" "$tmp" || fail "cannot copy build.yaml"

afdata text replace "$tmp" --from-line "$target_line" --through-line "$target_line" \
  --old="$old" --new="$new" --count 1 > /dev/null 2>&1 || fail "line replacement failed"

# Verify the staged file before publishing it.
new_eq=$(afdata bool equals "$tmp" --input-format yaml "$KEY_PATH" --equals-json 3 --raw) || fail "staged check failed"
[[ $new_eq == true ]] || fail "staged value is not 3"
afdata read "$tmp" --input-format yaml "$KEY_PATH" --require-source-type integer --raw --to text > /dev/null 2>&1 \
  || fail "staged value is not an integer"
size_old=$(wc -c < "$f") || fail "cannot size build.yaml"
size_new=$(wc -c < "$tmp") || fail "cannot size staged file"
[[ ${size_old// /} == ${size_new// /} ]] || fail "staged size changed"
diff_bytes=$(cmp -l -- "$f" "$tmp" 2>/dev/null | wc -l)
diff_bytes=${diff_bytes// /}
[[ $diff_bytes == 1 ]] || fail "staged file differs in $diff_bytes bytes, expected 1"

mv -f -- "$tmp" "$f" || fail "cannot replace build.yaml"
tmp=""
exit 0
