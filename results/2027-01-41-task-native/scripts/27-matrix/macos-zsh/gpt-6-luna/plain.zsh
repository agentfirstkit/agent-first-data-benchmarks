#!/bin/zsh
emulate -L zsh
setopt NO_UNSET

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

(( $# >= 1 )) || fail 'ROOT argument is required'
root_arg=$1
[[ -d "$root_arg" && ! -L "$root_arg" ]] || fail 'ROOT must be a directory, not a link'
cd -- "$root_arg" || fail 'cannot enter ROOT'
root_abs=$PWD
file="$root_abs/build.yaml"
[[ -f "$file" && ! -L "$file" ]] || fail 'build.yaml must be a regular file, not a link'

iconv -f UTF-8 -t UTF-8 "$file" >/dev/null
(( $? == 0 )) || fail 'build.yaml is not valid UTF-8'

# Parse a scalar from its value portion. Results: scalar_kind and scalar_token.
parse_scalar() {
  local text=$1 n i ch next quote closed comment_at
  scalar_kind=''
  scalar_token=''
  n=${#text}
  while (( n > 0 )) && [[ ${text[$n]} == ' ' ]]; do
    text=${text[1,$((n - 1))]}
    (( n-- ))
  done
  while [[ ${text[1]} == ' ' ]]; do
    text=${text# }
  done
  [[ -n $text ]] || return 1

  if [[ ${text[1]} == "'" || ${text[1]} == '"' ]]; then
    quote=${text[1]}
    i=2
    closed=0
    while (( i <= ${#text} )); do
      ch=${text[$i]}
      if [[ $quote == '"' && $ch == $'\\' ]]; then
        (( i++ ))
        (( i <= ${#text} )) || return 1
        next=${text[$i]}
        case $next in
          0|a|b|t|n|v|f|r|e|' '|\"|/|\\|N|_|L|P)
            (( i++ ))
            ;;
          x|u|U)
            local hex_count=2
            [[ $next == u ]] && hex_count=4
            [[ $next == U ]] && hex_count=8
            (( i++ ))
            (( i + hex_count - 1 <= ${#text} )) || return 1
            local hex_digits=${text[$i,$((i + hex_count - 1))]}
            [[ $hex_digits =~ '^[0-9A-Fa-f]+$' ]] || return 1
            (( ${#hex_digits} == hex_count )) || return 1
            (( i += hex_count ))
            ;;
          *) return 1 ;;
        esac
        continue
      fi
      if [[ $ch == $quote ]]; then
        if [[ $quote == "'" && ${text[$((i + 1))]} == "'" ]]; then
          (( i += 2 ))
          continue
        fi
        closed=1
        break
      fi
      (( i++ ))
    done
    (( closed == 1 )) || return 1
    scalar_token=${text[1,$i]}
    scalar_kind=quoted
    (( i++ ))
    local suffix=${text[$i,-1]}
    while [[ ${suffix[1]} == ' ' ]]; do suffix=${suffix# }; done
    if [[ -n $suffix ]]; then
      [[ ${suffix[1]} == '#' && ${text[$i]} == ' ' ]] || return 1
    fi
    return 0
  fi

  # A comment begins at # only when preceded by a space.
  comment_at=0
  for (( i = 1; i <= ${#text}; i++ )); do
    ch=${text[$i]}
    if [[ $ch == '#' && $i -gt 1 && ${text[$((i - 1))]} == ' ' ]]; then
      comment_at=$i
      break
    fi
  done
  if (( comment_at > 0 )); then
    text=${text[1,$((comment_at - 1))]}
    while (( ${#text} > 0 )) && [[ ${text[-1]} == ' ' ]]; do
      text=${text[1,-2]}
    done
  fi
  [[ -n $text ]] || return 1
  ch=${text[1]}
  [[ $ch != ['&*!|>{}[ ],'] ]] || return 1
  if [[ ( $ch == '-' || $ch == '?' ) && ( ${#text} == 1 || ${text[2]} == ' ' ) ]]; then
    return 1
  fi
  for (( i = 1; i <= ${#text}; i++ )); do
    if [[ ${text[$i]} == ':' && ( $i == ${#text} || ${text[$((i + 1))]} == ' ' ) ]]; then
      return 1
    fi
  done
  scalar_kind=plain
  scalar_token=$text
  return 0
}

typeset -A seen
typeset -a indent_stack path_stack
integer depth=0 pending=0 pending_indent=0 line_no=0 target_line=0 target_count=0
pending_path=''
exec 3< "$file" || fail 'cannot read build.yaml'
while :; do
  raw=''
  IFS= read -r raw <&3
  read_status=$?
  if (( read_status != 0 )) && [[ -z $raw ]]; then
    break
  fi
  (( line_no++ ))
  clean=$raw
  if [[ $clean == *$'\r' ]]; then clean=${clean%$'\r'}; fi
  [[ $clean != *$'\r'* && $clean != *$'\t'* ]] || fail "invalid control whitespace on line $line_no"

  body=$clean
  integer indent=0
  while [[ ${body[1]} == ' ' ]]; do
    body=${body# }
    (( indent++ ))
  done
  [[ -n $body ]] || continue
  [[ ${body[1]} == '#' ]] && continue

  if (( pending )); then
    if (( indent > pending_indent )); then
      (( depth++ ))
      indent_stack[$depth]=$indent
      path_stack[$depth]=$pending_path
      pending=0
    else
      pending=0
    fi
  fi
  if (( depth == 0 )); then
    (( indent == 0 )) || fail "unexpected indentation on line $line_no"
    depth=1
    indent_stack[1]=0
    path_stack[1]=''
  else
    while (( depth > 1 && indent < indent_stack[$depth] )); do
      (( depth-- ))
    done
    (( indent == indent_stack[$depth] )) || fail "invalid indentation on line $line_no"
  fi

  [[ "$body" =~ '^([A-Za-z_][A-Za-z0-9_-]*):([ ]+|$)(.*)$' ]] || fail "malformed mapping entry on line $line_no"
  key=${match[1]}
  value_text=${match[3]}
  scope=${path_stack[$depth]}
  if [[ -n $scope ]]; then fullpath="$scope.$key"; else fullpath=$key; fi
  seen_key="$scope|$key"
  [[ -z ${seen[$seen_key]-} ]] || fail "duplicate key on line $line_no"
  seen[$seen_key]=1

  # A blank value can introduce a child mapping, or represent a null scalar.
  value_trim=$value_text
  while [[ ${value_trim[1]} == ' ' ]]; do value_trim=${value_trim# }; done
  if [[ -z $value_trim || ${value_trim[1]} == '#' ]]; then
    pending=1
    pending_indent=$indent
    pending_path=$fullpath
    continue
  fi

  parse_scalar "$value_text" || fail "invalid scalar on line $line_no"
  if [[ $fullpath == 'jobs.test.strategy.matrix.retry' ]]; then
    (( target_count++ ))
    (( target_count == 1 )) || fail 'duplicate retry field'
    [[ $scalar_kind == plain && $scalar_token == '2' ]] || fail 'retry must be the integer 2'
    [[ "$clean" =~ '^([ ]*retry:[ ]*)2([ ]*(#.*)?)$' ]] || fail "malformed retry field on line $line_no"
    target_prefix=${match[1]}
    target_suffix=${match[2]}
    target_line=$line_no
    target_cr=''
    [[ $raw == *$'\r' ]] && target_cr=$'\r'
  fi
done
exec 3<&-
(( target_count == 1 )) || fail 'required jobs.test.strategy.matrix.retry integer is missing'

# Create a sibling temporary only after complete validation. Re-read the source
# and change only the scalar token; retain each original line ending verbatim.
tmp=$(mktemp "$root_abs/.build.yaml.XXXXXXXX") || fail 'cannot create temporary file'
cleanup() {
  if [[ -n ${tmp-} ]]; then rm -f -- "$tmp"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
exec 3< "$file" || fail 'cannot reread build.yaml'
exec 4> "$tmp" || fail 'cannot write temporary file'
integer output_line=0 output_status=0
while :; do
  raw=''
  IFS= read -r raw <&3
  read_status=$?
  if (( read_status != 0 )) && [[ -z $raw ]]; then
    break
  fi
  (( output_line++ ))
  if (( output_line == target_line )); then
    output="$target_prefix"'3'"$target_suffix"
    [[ $raw == *$'\r' ]] && output+=$'\r'
  else
    output=$raw
  fi
  if (( read_status == 0 )); then
    printf '%s\n' "$output" >&4
  else
    printf '%s' "$output" >&4
  fi
  output_status=$?
  (( output_status == 0 )) || break
done
exec 3<&-
exec 4>&-
(( output_status == 0 )) || fail 'cannot write updated content'
(( output_line == line_no )) || fail 'build.yaml changed during processing'

# Writing through the existing regular file preserves its permissions and other
# file metadata. No links or concurrent writers are accepted by this script.
cat -- "$tmp" > "$file"
(( $? == 0 )) || fail 'cannot update build.yaml'
rm -f -- "$tmp" || fail 'cannot remove temporary file'
tmp=''
trap - EXIT HUP INT TERM
exit 0
