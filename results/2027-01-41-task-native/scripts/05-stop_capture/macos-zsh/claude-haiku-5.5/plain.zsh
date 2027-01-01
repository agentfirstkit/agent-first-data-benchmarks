#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Changes the boolean value of audio.capture from true to false in
# ROOT/recording.yaml. All other bytes are preserved. Any invalid input
# exits nonzero before the file is modified.

emulate -L zsh
setopt noglob
export LC_ALL=C

die() {
  print -r -- "error: $*" >&2
  exit 1
}

if (( $# != 1 )); then
  print -r -- "usage: solution.zsh ROOT" >&2
  exit 2
fi

root=$1
[[ -n $root ]] || die "ROOT is empty"
[[ ! -L $root ]] || die "ROOT is a link"
[[ -d $root ]] || die "ROOT is not a directory"

file=$root/recording.yaml
[[ ! -L $file ]] || die "recording.yaml is a link"
[[ -f $file ]] || die "recording.yaml is missing or not a regular file"
[[ -r $file ]] || die "recording.yaml is not readable"
[[ -w $file ]] || die "recording.yaml is not writable"

iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null 2>&1
(( $? == 0 )) || die "recording.yaml is not valid UTF-8"

tr -d '\000' < "$file" > /dev/null 2>&1
cmp -s -- "$file" <(tr -d '\000' < "$file")
(( $? == 0 )) || die "recording.yaml contains NUL bytes"

# Accepts a single-line scalar: double-quoted, single-quoted or plain.
check_scalar() {
  local v=$1 tok re
  re='^"([^"\\]|\\.)*"( *| +#.*)$'
  [[ $v =~ $re ]] && return 0
  re="^'([^']|'')*'( *| +#.*)$"
  [[ $v =~ $re ]] && return 0
  tok=$v
  if [[ $v == *" #"* ]]; then
    tok=${v%%" #"*}
  fi
  re='^(.*[^ ]) *$'
  [[ $tok =~ $re ]] && tok=$match[1]
  re='^[A-Za-z0-9_./~+(-]'
  [[ $tok =~ $re ]] || return 1
  [[ $tok != "- "* && $tok != - ]] || return 1
  [[ $tok != *": "* && $tok != *: ]] || return 1
  return 0
}

typeset -a lines ind mid lpname lpmid
typeset -A seen
typeset -i depth=1 next_id=1 pending=0 prev_ind=0 prev_mid=0 n target=0 lineno=0 st
ind=(0)
mid=(0)
lpname=("")
lpmid=(-1)
prevkey=""
re_entry='^( *)([A-Za-z0-9_][A-Za-z0-9_-]*):(.*)$'
re_blank='^ *$'
re_comment='^ *#'
re_true='^true( *| +#.*)$'

while :; do
  IFS= read -r line
  st=$?
  if (( st != 0 )) && [[ -z $line ]]; then
    break
  fi
  lineno+=1
  if (( st == 0 )); then
    full="$line"$'\n'
  else
    full=$line
  fi
  lines+=("$full")
  body=$line
  if (( st == 0 )) && [[ $body == *$'\r' ]]; then
    body=${body%$'\r'}
  fi
  [[ $body != *$'\r'* ]] || die "line $lineno: stray carriage return"

  if [[ $body =~ $re_blank || $body =~ $re_comment ]]; then
    continue
  fi
  [[ $body != *$'\t'* ]] || die "line $lineno: tab character"
  [[ $body =~ $re_entry ]] || die "line $lineno: unsupported syntax"

  n=${#match[1]}
  key=${match[2]}
  rest=${match[3]}
  if [[ -n $rest && $rest != " "* ]]; then
    die "line $lineno: invalid key syntax"
  fi

  if (( pending && n > ind[depth] )); then
    depth+=1
    ind[depth]=$n
    mid[depth]=$next_id
    next_id+=1
    lpname[depth]=$prevkey
    lpmid[depth]=$prev_mid
  else
    while (( n < ind[depth] )); do
      (( depth -= 1 ))
    done
    (( n == ind[depth] )) || die "line $lineno: bad indentation"
  fi

  k="${mid[depth]}:$key"
  [[ -z ${seen[$k]} ]] || die "line $lineno: duplicate key $key"
  seen[$k]=1

  [[ $rest =~ '^ *(.*)$' ]]
  v=$match[1]
  if [[ -z $v || $v == \#* ]]; then
    pending=1
  else
    pending=0
    if [[ $key == capture && $depth -gt 1 && ${lpname[depth]} == audio && ${lpmid[depth]} == 0 ]]; then
      [[ $v =~ $re_true ]] || die "line $lineno: audio.capture must be boolean true"
      target=$lineno
    else
      check_scalar "$v" || die "line $lineno: unsupported value"
    fi
  fi
  prevkey=$key
  prev_mid=${mid[depth]}
  prev_ind=$n
done < "$file"

(( target > 0 )) || die "audio.capture boolean true not found"

lines[target]=${lines[target]/true/false}

out=""
for line in "${lines[@]}"; do
  out+=$line
done

printf '%s' "$out" >| "$file" || die "write failed"
exit 0
