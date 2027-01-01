#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Changes jobs.test.strategy.matrix.retry from integer 2 to 3 in ROOT/build.yaml.
LC_ALL=C
export LC_ALL

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

tmp=
cleanup() {
  if [[ -n $tmp ]]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

if (( $# < 1 )); then
  printf 'usage: %s ROOT [ARGS...]\n' "$0" >&2
  exit 2
fi

root=$1
case $root in
  -*) root=./$root ;;
esac
[[ -n $root ]] || die "empty ROOT"
if [[ -L $root || ! -d $root ]]; then
  die "ROOT is not a real directory"
fi

file=$root/build.yaml
if [[ -L $file || ! -f $file ]]; then
  die "build.yaml is missing or not a regular file"
fi
if [[ ! -r $file || ! -w $file ]]; then
  die "build.yaml is not readable and writable"
fi

# UTF-8 validity
iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null 2>&1 || die "build.yaml is not valid UTF-8"

# No NUL bytes
nul=$(tr -cd '\000' < "$file" | wc -c) || die "cannot inspect build.yaml"
(( nul == 0 )) || die "build.yaml contains NUL bytes"

# Read lines, preserving bytes (CR, spaces); remember whether last line is terminated
lines=()
terminated=1
while :; do
  IFS= read -r line
  rc=$?
  if (( rc != 0 )); then
    if [[ -n $line ]]; then
      lines+=("$line")
      terminated=0
    fi
    break
  fi
  lines+=("$line")
done < "$file"

(( ${#lines[@]} > 0 )) || die "build.yaml is empty"

bom=
if [[ ${lines[0]} == $'\xef\xbb\xbf'* ]]; then
  bom=$'\xef\xbb\xbf'
  lines[0]=${lines[0]:3}
fi

re_blank='^ *$'
re_comment='^ *#'
re_key='^( *)([A-Za-z0-9_][A-Za-z0-9_.-]*):(( +)(.*))?$'
re_dq='^"([^"\\]|\\.)*"( +#.*)?$'
re_sq="^'([^']|'')*'( +#.*)?$"

declare -a lvl_ind=(0)
declare -a lvl_path=("")
declare -A seen=()
last_ind=0
last_empty=0
last_path=""
target=-1
target_ok=0
target_prefix=0
target_path="jobs/test/strategy/matrix/retry"

for i in "${!lines[@]}"; do
  n=$((i + 1))
  c=${lines[i]%$'\r'}

  if [[ $c =~ $re_blank || $c =~ $re_comment ]]; then
    continue
  fi

  [[ $c =~ $re_key ]] || die "line $n: malformed or unsupported syntax"
  ind=${#BASH_REMATCH[1]}
  key=${BASH_REMATCH[2]}
  kprefix=$(( ${#BASH_REMATCH[1]} + ${#BASH_REMATCH[2]} + 1 + ${#BASH_REMATCH[4]} ))
  rest=${BASH_REMATCH[5]}
  while [[ $rest == *' ' ]]; do
    rest=${rest% }
  done

  if (( ind > last_ind )); then
    (( last_empty == 1 )) || die "line $n: unexpected deeper indentation"
    lvl_ind+=("$ind")
    lvl_path+=("$last_path")
  else
    while (( lvl_ind[-1] > ind )); do
      unset 'lvl_ind[-1]'
      unset 'lvl_path[-1]'
    done
    (( lvl_ind[-1] == ind )) || die "line $n: inconsistent indentation"
  fi

  parent=${lvl_path[-1]}
  if [[ -n $parent ]]; then
    fp=$parent/$key
  else
    fp=$key
  fi
  [[ -z ${seen[$fp]+x} ]] || die "line $n: duplicate key '$fp'"
  seen[$fp]=1

  last_ind=$ind
  last_path=$fp

  if [[ -z $rest || $rest == \#* ]]; then
    last_empty=1
    continue
  fi
  last_empty=0

  plain=0
  if [[ $rest == \"* ]]; then
    [[ $rest =~ $re_dq ]] || die "line $n: unsupported double-quoted scalar"
  elif [[ $rest == \'* ]]; then
    [[ $rest =~ $re_sq ]] || die "line $n: unsupported single-quoted scalar"
  else
    case $rest in
      [\|\>\&\*\!\%\@\`\[\]\{\}\,\#\?\:]*) die "line $n: unsupported scalar or indicator" ;;
      -|-\ *) die "line $n: unsupported sequence or scalar" ;;
    esac
    val=${rest%% \#*}
    while [[ $val == *' ' ]]; do
      val=${val% }
    done
    if [[ $val == *': '* || $val == *: ]]; then
      die "line $n: invalid plain scalar"
    fi
    plain=1
  fi

  if [[ $fp == "$target_path" ]]; then
    target=$i
    target_prefix=$kprefix
    if (( plain == 1 )) && [[ $val == 2 ]]; then
      target_ok=1
    fi
  fi
done

(( target >= 0 )) || die "jobs.test.strategy.matrix.retry not found"
(( target_ok == 1 )) || die "jobs.test.strategy.matrix.retry is not integer 2"

# Replace only the '2' byte of the target value.
tl=${lines[target]}
lines[target]=${tl:0:target_prefix}3${tl:target_prefix+1}

tmp=$(mktemp -- "$root/.build.yaml.XXXXXX") || die "cannot create temporary file"

emit() {
  printf '%s' "$bom" || return 1
  local last=$(( ${#lines[@]} - 1 )) j
  for j in "${!lines[@]}"; do
    printf '%s' "${lines[j]}" || return 1
    if (( j != last || terminated == 1 )); then
      printf '\n' || return 1
    fi
  done
  return 0
}

emit > "$tmp" || die "cannot write temporary file"
cat -- "$tmp" > "$file" || die "cannot update build.yaml"
rm -f -- "$tmp" || die "cannot remove temporary file"
tmp=
exit 0
