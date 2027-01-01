#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Changes audio.capture from true to false in ROOT/recording.yaml.
# Validates everything first; on any error the file is left unchanged.
export LC_ALL=C

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

[ "$#" -ge 1 ] || die "usage: $0 ROOT [ARGS...]"
root=$1
[ -n "$root" ] || die "ROOT is empty"
if [ -L "$root" ] || [ ! -d "$root" ]; then
  die "ROOT is not a directory (or is a link): $root"
fi

file=$root/recording.yaml
if [ -L "$file" ] || [ ! -f "$file" ]; then
  die "recording.yaml is missing or not a regular file"
fi
[ -r "$file" ] || die "recording.yaml is not readable"

# No NUL bytes (bash variables cannot hold them).
if ! tr -d '\000' < "$file" | cmp -s - "$file"; then
  die "recording.yaml contains NUL bytes"
fi
# Must be valid UTF-8.
iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null 2>&1 || die "recording.yaml is not valid UTF-8"

# Does the file end with a newline? (empty result or LF means yes)
last=$(tail -c 1 -- "$file"; printf x)
last=${last%x}
if [ -z "$last" ] || [ "$last" = $'\n' ]; then ends_nl=1; else ends_nl=0; fi

mapfile -t lines < "$file" || die "cannot read recording.yaml"

declare -A seen=()
st_ind=(); st_path=(); st_open=(); st_child=()
depth=0
tgt=-1
tgt_bom=""; tgt_cr=""; tgt_lead=""; tgt_t=""; tgt_rest=""

for idx in "${!lines[@]}"; do
  raw=${lines[idx]}
  s=$raw
  bom=""; cr=""
  if [ "$idx" -eq 0 ] && [[ $s == $'\xef\xbb\xbf'* ]]; then
    bom=${s:0:3}; s=${s:3}
  fi
  if [[ $s == *$'\r' ]]; then cr=$'\r'; s=${s%$'\r'}; fi
  [[ $s != *$'\r'* ]] || die "stray CR on line $((idx+1))"

  # Blank line or comment line: skip.
  t=${s#"${s%%[![:blank:]]*}"}
  if [ -z "$t" ] || [[ $t == \#* ]]; then continue; fi

  indent=$(( ${#s} - ${#t} ))
  lead=${s:0:indent}
  [[ $lead != *$'\t'* ]] || die "tab indentation on line $((idx+1))"

  if [[ $t =~ ^([A-Za-z_][A-Za-z0-9_-]*)[[:blank:]]*:([[:blank:]].*)?$ ]]; then
    key=${BASH_REMATCH[1]}
    rest=${BASH_REMATCH[2]}
    rest=${rest#"${rest%%[![:blank:]]*}"}
  else
    die "unsupported or malformed line $((idx+1))"
  fi

  isopen=0
  if [ -z "$rest" ] || [[ $rest == \#* ]]; then isopen=1; fi
  if [ "$isopen" -eq 0 ]; then
    case ${rest:0:1} in
      '|'|'>'|'&'|'*'|'!'|'%'|'@'|'`'|'['|'{')
        die "unsupported value on line $((idx+1))" ;;
    esac
  fi

  # Structure: find parent by indentation.
  while (( depth > 0 && st_ind[depth-1] >= indent )); do
    (( depth-- ))
  done
  if (( depth > 0 )); then
    p=$((depth-1))
    (( st_open[p] == 1 )) || die "child under scalar on line $((idx+1))"
    if (( st_child[p] < 0 )); then
      st_child[p]=$indent
    elif (( indent != st_child[p] )); then
      die "inconsistent indentation on line $((idx+1))"
    fi
    path=${st_path[p]}.$key
  else
    (( indent == 0 )) || die "unexpected indentation on line $((idx+1))"
    path=$key
  fi

  [ -z "${seen[$path]+x}" ] || die "duplicate key $path on line $((idx+1))"
  seen[$path]=1

  if [[ $path == audio.capture ]]; then
    if (( isopen == 1 )) || ! [[ $rest =~ ^true([[:blank:]]+#.*)?[[:blank:]]*$ ]]; then
      die "audio.capture is not boolean true on line $((idx+1))"
    fi
    tgt=$idx; tgt_bom=$bom; tgt_cr=$cr; tgt_lead=$lead; tgt_t=$t; tgt_rest=$rest
  fi

  st_ind[depth]=$indent
  st_path[depth]=$path
  st_open[depth]=$isopen
  st_child[depth]=-1
  (( depth++ ))
done

(( tgt >= 0 )) || die "audio.capture is missing"

newt=${tgt_t%"$tgt_rest"}false${tgt_rest:4}
lines[tgt]=$tgt_bom$tgt_lead$newt$tgt_cr

out=""
for line in "${lines[@]}"; do
  out+=$line$'\n'
done
if (( ends_nl == 0 )); then
  out=${out%$'\n'}
fi

printf '%s' "$out" > "$file" || die "cannot write recording.yaml"
exit 0
