#!/bin/zsh -f

emulate -LR zsh

fail() {
  print -u2 -r -- "$1"
  exit 1
}

if (( $# != 1 )); then
  fail 'usage: solution.zsh ROOT'
fi
root=$1
if [[ -z $root ]]; then
  fail 'ROOT must not be empty'
fi
if [[ $root != /* ]]; then
  root="./$root"
fi
if [[ ! -d $root ]]; then
  fail "ROOT is not a directory: $root"
fi
cd -- "$root"
if (( $? != 0 )); then
  fail "cannot enter ROOT: $root"
fi
if [[ ! -d drawings ]]; then
  fail 'drawings is not a directory'
fi
if [[ -L catalog.json ]]; then
  fail 'catalog.json must not be a symbolic link'
fi
if [[ -e catalog.json && ! -f catalog.json ]]; then
  fail 'catalog.json is not a regular file'
fi

export LC_COLLATE=C
files=( drawings/**/*.svg(ND.) )
# Sort as UTF-8 byte strings; UTF-8 preserves Unicode code-point order.
for (( i = 2; i <= ${#files}; ++i )); do
  item=$files[i]
  j=$(( i - 1 ))
  while (( j >= 1 )) && [[ $item < $files[j] ]]; do
    files[j+1]=$files[j]
    (( --j ))
  done
  files[j+1]=$item
done

json='['
first=1
for filepath in "${files[@]}"; do
  relative=${filepath#drawings/}
  chars=( ${(s::)relative} )
  quoted='"'
  for ch in "${chars[@]}"; do
    case $ch in
      '"') quoted+='\"' ;;
      '\') quoted+='\\' ;;
      *)
        if [[ $ch == "'" ]]; then
          code=39
        else
          printf -v code '%d' "'$ch"
          if (( $? != 0 )); then
            fail 'could not encode a path as JSON'
          fi
        fi
        if (( code < 32 )); then
          printf -v escaped '\\u%04x' "$code"
          if (( $? != 0 )); then
            fail 'could not encode a path as JSON'
          fi
          quoted+=$escaped
        else
          quoted+=$ch
        fi
        ;;
    esac
  done
  quoted+='"'
  if (( first )); then
    first=0
  else
    json+=', '
  fi
  json+=$quoted
done
json+=']'

# Pick a fresh sibling so publication can be an atomic rename.
tmp=''
for (( n = 0; n < 1000; ++n )); do
  candidate="./.catalog.json.tmp.$$.$n"
  if [[ ! -e $candidate && ! -L $candidate ]]; then
    tmp=$candidate
    break
  fi
done
if [[ -z $tmp ]]; then
  fail 'could not choose a temporary report path'
fi
if ! ( setopt noclobber; : > "$tmp" ); then
  fail 'could not create the temporary report'
fi
cleanup() {
  if [[ -n $tmp ]]; then
    rm -f "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

print -r -- "$json" > "$tmp"
if (( $? != 0 )); then
  fail 'could not write the temporary report'
fi
if ! mv -f "$tmp" ./catalog.json; then
  fail 'could not publish catalog.json'
fi
tmp=''
trap - EXIT HUP INT TERM
exit 0
