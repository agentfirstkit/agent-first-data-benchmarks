#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Changes jobs.test.strategy.matrix.retry from integer 2 to integer 3
# in ROOT/build.yaml. All other bytes are preserved. Nothing is written
# unless the whole file validates.

emulate -L zsh
setopt extendedglob
export LC_ALL=C

die() {
  print -r -- "solution.zsh: error: $*" >&2
  exit 1
}

(( $# == 1 )) || die "usage: solution.zsh ROOT"

root=$1
[[ -n $root ]] || die "ROOT is empty"
[[ -d $root ]] || die "ROOT is not a directory"
[[ ! -L $root ]] || die "ROOT is a symbolic link"

target=$root/build.yaml
[[ -e $target || -L $target ]] || die "build.yaml is missing"
[[ ! -L $target ]] || die "build.yaml is a symbolic link"
[[ -f $target ]] || die "build.yaml is not a regular file"
[[ -r $target && -w $target ]] || die "build.yaml is not readable and writable"
[[ -s $target ]] || die "build.yaml is empty"

# Byte-level checks: no NUL bytes, valid UTF-8.
if ! tr -d '\000' < "$target" | cmp -s - "$target"; then
  die "build.yaml contains NUL bytes"
fi
iconv -f UTF-8 -t UTF-8 < "$target" >/dev/null 2>&1 || die "build.yaml is not valid UTF-8"

typeset -a sIndent sPath
n=0
pend=0
pendPath=""
seen=$'\n'
hit=0
out=""
lineNo=0

while :; do
  IFS= read -r line
  st=$?
  if (( st == 0 )); then
    term=$'\n'
  elif [[ -n $line ]]; then
    term=""
  else
    break
  fi
  (( lineNo++ ))

  cr=""
  if [[ $line == *$'\r' ]]; then
    cr=$'\r'
    line=${line%$'\r'}
  fi
  if [[ $line == *$'\r'* || $line == *$'\t'* ]]; then
    die "line $lineNo: stray CR or tab character"
  fi
  L=$line

  stripped=${line##[ ]#}
  if [[ -z $stripped || $stripped == \#* ]]; then
    out+=$L$cr$term
    continue
  fi

  # Simple "key: value" lines only.
  [[ $stripped == *:* ]] || die "line $lineNo: expected a mapping entry"
  key=${stripped%%:*}
  [[ -n $key && $key != *[^A-Za-z0-9_-]* ]] || die "line $lineNo: unsupported key"
  rest=${stripped#*:}
  if [[ -n $rest && $rest != " "* ]]; then
    die "line $lineNo: missing space after colon"
  fi
  ws=${rest%%[! ]*}
  val=${rest#"$ws"}

  i=$(( ${#line} - ${#stripped} ))

  # Indentation / structure tracking.
  if (( n == 0 )); then
    (( i == 0 )) || die "line $lineNo: bad top-level indentation"
    n=1
    sIndent[1]=0
    sPath[1]=""
  elif (( pend )) && (( i > sIndent[n] )); then
    n=$(( n + 1 ))
    sIndent[n]=$i
    sPath[n]=$pendPath
    pend=0
  else
    pend=0
    while (( n > 0 && sIndent[n] > i )); do
      n=$(( n - 1 ))
    done
    (( n > 0 && sIndent[n] == i )) || die "line $lineNo: bad indentation"
  fi

  parent=${sPath[n]}
  kpath=$key
  [[ -n $parent ]] && kpath=$parent.$key

  if [[ $seen == *$'\n'$kpath$'\n'* ]]; then
    die "line $lineNo: duplicate key $kpath"
  fi
  seen+=$kpath$'\n'

  if [[ -z $val || $val == \#* ]]; then
    # Null value: may introduce a nested block mapping.
    pend=1
    pendPath=$kpath
    if [[ $kpath == jobs.test.strategy.matrix.retry ]]; then
      die "retry has no integer value"
    fi
    out+=$L$cr$term
    continue
  fi

  vnc=$val
  if [[ $val == *" #"* ]]; then
    vnc=${val%%" #"*}
  fi
  scalar=${vnc%%[ ]#}

  case $scalar in
    [\&\*\!\|\>\%\@\`\{\[\'\"\?]*) die "line $lineNo: unsupported scalar form" ;;
  esac
  if [[ $scalar == "-" || $scalar == "- "* || $scalar == *": "* || $scalar == *: ]]; then
    die "line $lineNo: unsupported scalar form"
  fi

  if [[ $kpath == jobs.test.strategy.matrix.retry ]]; then
    [[ $scalar == 2 ]] || die "retry is not integer 2"
    hit=1
    pre=${line%%:*}:
    after=${line#*:}
    L=$pre$ws"3"${after#"$ws"2}
  fi
  out+=$L$cr$term
done < "$target"

(( n > 0 )) || die "build.yaml has no mapping entries"
(( hit == 1 )) || die "jobs.test.strategy.matrix.retry not found"

printf '%s' "$out" > "$target" || die "write failed"
exit 0
