#!/bin/zsh
# Change ROOT/recording.yaml's audio.capture boolean true to false.
emulate -LR zsh
setopt NO_UNSET PIPE_FAIL

fail() {
  print -ru2 -- "solution.zsh: $1"
  exit 1
}

char_at() {
  REPLY=${1:$(( $2 - 1 )):1}
}

[[ $# -eq 1 ]] || fail 'expected exactly one ROOT argument'
root=$1
[[ -n $root && -d $root && ! -L $root ]] || fail 'ROOT must be an existing directory'
[[ $root == /* ]] || root="${PWD}/${root}"
file="${root}/recording.yaml"
[[ -f $file && ! -L $file ]] || fail 'recording.yaml is missing or is not a regular file'

iconv -f UTF-8 -t UTF-8 "$file" >/dev/null 2>&1
(( $? == 0 )) || fail 'recording.yaml is not valid UTF-8'
hexbytes=$(od -An -v -t x1 "$file" 2>/dev/null)
(( $? == 0 )) || fail 'could not inspect recording.yaml'
[[ $hexbytes != *00* ]] || fail 'recording.yaml contains a NUL byte'
hexbytes=${hexbytes//$'\n'/ }
for byte in 01 02 03 04 05 06 07 08 0b 0c 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 1e 1f 7f; do
  [[ " $hexbytes " != *" $byte "* ]] || fail 'recording.yaml contains a non-printable byte'
done

typeset -a raw_lines line_terminated
while true; do
  line=''
  IFS= read -r line
  read_status=$?
  if (( read_status == 0 )); then
    raw_lines+=("$line")
    line_terminated+=(1)
  elif [[ -n $line ]]; then
    raw_lines+=("$line")
    line_terminated+=(0)
    break
  else
    break
  fi
done < "$file"

# Decode and validate a single-line YAML quoted scalar; result is $decoded.
decode_quoted() {
  local text=$1 q=$2 i=2 n=${#1} c esc hex code
  decoded=''
  (( n >= 2 )) || return 1
  char_at "$text" 1; [[ $REPLY == "$q" ]] || return 1
  char_at "$text" "$n"; [[ $REPLY == "$q" ]] || return 1
  if [[ $q == "'" ]]; then
    while (( i < n )); do
      char_at "$text" "$i"; c=$REPLY
      if [[ $c == "'" ]]; then
        char_at "$text" "$((i+1))"
        [[ $REPLY == "'" ]] || return 1
        decoded+="'"
        (( i += 2 ))
      else
        decoded+="$c"
        (( i++ ))
      fi
    done
    return 0
  fi
  while (( i < n )); do
    char_at "$text" "$i"; c=$REPLY
    if [[ $c != \\ ]]; then
      decoded+="$c"
      (( i++ ))
      continue
    fi
    (( i++ ))
    (( i < n )) || return 1
    char_at "$text" "$i"; esc=$REPLY
    case $esc in
      '"'|\\|/) decoded+="$esc" ;;
      0) return 1 ;;
      a) decoded+=$'\a' ;;
      b) decoded+=$'\b' ;;
      t) decoded+=$'\t' ;;
      n) decoded+=$'\n' ;;
      v) decoded+=$'\v' ;;
      f) decoded+=$'\f' ;;
      r) decoded+=$'\r' ;;
      e) decoded+=$'\e' ;;
      N) decoded+=$'\u0085' ;;
      _) decoded+=$'\u00a0' ;;
      L) decoded+=$'\u2028' ;;
      P) decoded+=$'\u2029' ;;
      x|u|U)
        case $esc in
          x) hex=${text:$i:2}; (( i += 2 )) ;;
          u) hex=${text:$i:4}; (( i += 4 )) ;;
          U) hex=${text:$i:8}; (( i += 8 )) ;;
        esac
        [[ ${#hex} -eq 2 || ${#hex} -eq 4 || ${#hex} -eq 8 ]] || return 1
        [[ $hex != *[^0-9A-Fa-f]* ]] || return 1
        (( code = 16#$hex ))
        (( code != 0 && code <= 0x10ffff && (code < 0xd800 || code > 0xdfff) )) || return 1
        (( code == 9 || code == 10 || code == 13 || code >= 32 )) || return 1
        (( code < 0x7f || code == 0x85 || code >= 0xa0 )) || return 1
        (( code % 0x10000 != 0xfffe && code % 0x10000 != 0xffff )) || return 1
        case $esc in
          x) printf -v c '%b' "\\u00${hex}" ;;
          u) printf -v c '%b' "\\u${hex}" ;;
          U) printf -v c '%b' "\\U${hex}" ;;
        esac
        (( $? == 0 )) || return 1
        decoded+="$c"
        ;;
      *) return 1 ;;
    esac
    (( i++ ))
  done
  return 0
}

# Input $1 is a mapping-entry line without indentation. Results are
# key_value, separator_index (1-based), and key_is_quoted.
parse_key() {
  local s=$1 n=${#1} i=1 c quote='' escaped=0 endkey key_text
  key_value=''; separator_index=0; key_is_quoted=0
  while (( i <= n )); do
    char_at "$s" "$i"; c=$REPLY
    if [[ -n $quote ]]; then
      if [[ $quote == '"' && $escaped -eq 1 ]]; then
        escaped=0
      elif [[ $quote == '"' && $c == \\ ]]; then
        escaped=1
      elif [[ $c == $quote ]]; then
        char_at "$s" "$((i+1))"
        if [[ $quote == "'" && $REPLY == "'" ]]; then
          (( i++ ))
        else
          quote=''
        fi
      fi
    elif (( i == 1 )) && [[ $c == "'" || $c == '"' ]]; then
      quote=$c
      key_is_quoted=1
    elif [[ $c == ':' ]]; then
      char_at "$s" "$((i+1))"
      if (( i == n )) || [[ $REPLY == ' ' || $REPLY == $'\t' ]]; then
        separator_index=$i
        break
      fi
    elif [[ $c == '#' ]]; then
      return 1
    fi
    (( i++ ))
  done
  [[ -z $quote && $separator_index -gt 0 ]] || return 1
  endkey=$((separator_index-1))
  while (( endkey > 0 )); do
    char_at "$s" "$endkey"
    [[ $REPLY == ' ' || $REPLY == $'\t' ]] || break
    (( endkey-- ))
  done
  key_text=${s:0:$((endkey))}
  if (( key_is_quoted )); then
    char_at "$key_text" 1; c=$REPLY
    decode_quoted "$key_text" "$c" || return 1
    key_value=$decoded
  else
    [[ $key_text != [\[\]\{\}\,\#\&\*\!\|\>\'\"\%\@\`]* ]] || return 1
    char_at "$key_text" 1; c=$REPLY
    if [[ $c == '-' || $c == '?' ]]; then
      char_at "$key_text" 2
      [[ $REPLY != ' ' && -n $REPLY ]] || return 1
    fi
    [[ $key_text != *$'\t'* ]] || return 1
    key_value=$key_text
  fi
  return 0
}

# Parse a value tail. Results: scalar_kind (empty/plain/quoted),
# scalar_token, and scalar_start (1-based position in $1).
parse_value() {
  local s=$1 n=${#1} i=1 c quote='' escaped=0 stop=0 end
  scalar_kind=empty; scalar_token=''; scalar_start=0
  while (( i <= n )); do
    char_at "$s" "$i"; [[ $REPLY == ' ' || $REPLY == $'\t' ]] || break
    (( i++ ))
  done
  (( i > n )) && return 0
  char_at "$s" "$i"; [[ $REPLY == '#' ]] && return 0
  scalar_start=$i
  c=$REPLY
  if [[ $c == "'" || $c == '"' ]]; then
    quote=$c; scalar_kind=quoted
    (( i++ ))
    while (( i <= n )); do
      char_at "$s" "$i"; c=$REPLY
      if [[ $quote == '"' && $escaped -eq 1 ]]; then
        escaped=0
      elif [[ $quote == '"' && $c == \\ ]]; then
        escaped=1
      elif [[ $c == $quote ]]; then
        char_at "$s" "$((i+1))"
        if [[ $quote == "'" && $REPLY == "'" ]]; then
          (( i++ ))
        else
          (( i++ )); stop=1; break
        fi
      fi
      (( i++ ))
    done
    (( stop == 1 )) || return 1
    scalar_token=${s:$((scalar_start-1)):$((i-scalar_start))}
    decode_quoted "$scalar_token" "$quote" || return 1
    while (( i <= n )); do
      char_at "$s" "$i"; [[ $REPLY == ' ' || $REPLY == $'\t' ]] || break
      (( i++ ))
    done
    if (( i <= n )); then
      char_at "$s" "$i"
      [[ $REPLY == '#' && $i -gt 1 ]] || return 1
      char_at "$s" "$((i-1))"; [[ $REPLY == ' ' || $REPLY == $'\t' ]] || return 1
    fi
    return 0
  fi

  scalar_kind=plain
  while (( i <= n )); do
    char_at "$s" "$i"; c=$REPLY
    if [[ $c == '#' && $i -gt $scalar_start ]]; then
      char_at "$s" "$((i-1))"
      [[ $REPLY == ' ' || $REPLY == $'\t' ]] && break
    fi
    if [[ $c == ':' ]]; then
      char_at "$s" "$((i+1))"
      if (( i == n )) || [[ $REPLY == ' ' || $REPLY == $'\t' ]]; then return 1; fi
    fi
    (( i++ ))
  done
  end=$((i-1))
  while (( end >= scalar_start )); do
    char_at "$s" "$end"; [[ $REPLY == ' ' || $REPLY == $'\t' ]] || break
    (( end-- ))
  done
  (( end >= scalar_start )) || { scalar_kind=empty; scalar_start=0; return 0; }
  scalar_token=${s:$((scalar_start-1)):$((end-scalar_start+1))}
  [[ $scalar_token != [\[\]\{\}\,\&\*\!\|\>\'\"\%\@\`]* ]] || return 1
  char_at "$scalar_token" 1; c=$REPLY
  if [[ $c == '-' || $c == '?' ]]; then
    char_at "$scalar_token" 2
    [[ $REPLY != ' ' && -n $REPLY ]] || return 1
  fi
  return 0
}

typeset -a stack_indent stack_id stack_pending stack_pending_key stack_audio_map
typeset -A seen_keys
stack_indent=(0); stack_id=(1); stack_pending=(0); stack_pending_key=(''); stack_audio_map=(0)
typeset -i next_map_id=1 target_count=0 target_good=0 replacement_line=0 replacement_start=0 replacement_length=0
 typeset -i map_started=0 document_started=0 document_ended=0

for (( li=1; li <= ${#raw_lines}; li++ )); do
  logical=${raw_lines[li]}
  if [[ $logical == *$'\r'* ]]; then
    [[ ${logical%$'\r'} != "$logical" && ${line_terminated[li]} == 1 ]] || fail 'malformed line ending in recording.yaml'
    logical=${logical%$'\r'}
    [[ $logical != *$'\r'* ]] || fail 'malformed line ending in recording.yaml'
  fi
  if (( li == 1 )) && [[ $logical == $'\uFEFF'* ]]; then
    logical=${logical:1}
  fi
  local_len=${#logical}
  (( local_len == 0 )) && continue
  indent=0
  while (( indent < local_len )); do
    char_at "$logical" "$((indent+1))"; [[ $REPLY == ' ' ]] || break
    (( indent++ ))
  done
  rest=${logical:$indent}
  [[ -n $rest ]] || continue
  char_at "$rest" 1
  [[ $REPLY == '#' ]] && continue
  [[ $REPLY == $'\t' ]] && fail 'tabs are not supported in YAML indentation'
  (( document_ended == 0 )) || fail 'content follows the YAML document end marker'

  if (( indent == 0 )); then
    if [[ $rest == ---* ]]; then
      marker_body=${rest:3}
      if [[ -z $marker_body || $marker_body == ' '* || $marker_body == $'\t'* ]]; then
        while [[ $marker_body == ' '* || $marker_body == $'\t'* ]]; do marker_body=${marker_body:1}; done
        [[ -z $marker_body || $marker_body == \#* ]] || fail 'malformed YAML document marker'
        (( map_started == 0 && document_started == 0 )) || fail 'unexpected YAML document start marker'
        document_started=1
        continue
      fi
    fi
    if [[ $rest == ...* ]]; then
      marker_body=${rest:3}
      if [[ -z $marker_body || $marker_body == ' '* || $marker_body == $'\t'* ]]; then
        while [[ $marker_body == ' '* || $marker_body == $'\t'* ]]; do marker_body=${marker_body:1}; done
        [[ -z $marker_body || $marker_body == \#* ]] || fail 'malformed YAML document marker'
        (( map_started == 1 && document_ended == 0 )) || fail 'unexpected YAML document end marker'
        document_ended=1
        continue
      fi
    fi
  fi

  while (( indent < stack_indent[-1] )); do
    stack_indent[-1]=(); stack_id[-1]=(); stack_pending[-1]=(); stack_pending_key[-1]=(); stack_audio_map[-1]=()
  done
  if (( indent != stack_indent[-1] )); then
    (( indent > stack_indent[-1] && stack_pending[-1] == 1 )) || fail 'malformed YAML indentation'
    (( next_map_id++ ))
    stack_indent+=("$indent"); stack_id+=("$next_map_id"); stack_pending+=(0); stack_pending_key+=('')
    if (( stack_id[-2] == 1 )) && [[ ${stack_pending_key[-2]} == audio ]]; then
      stack_audio_map+=(1)
    else
      stack_audio_map+=(0)
    fi
    stack_pending_key[-2]=''
  fi
  stack_pending[-1]=0
  parse_key "$rest" || fail 'malformed YAML mapping entry'
  map_started=1
  key=$key_value; sep=$separator_index; map_id=${stack_id[-1]}
  seen_key="${map_id}:${key}"
  [[ -z ${seen_keys[$seen_key]-} ]] || fail 'duplicate YAML key'
  seen_keys[$seen_key]=1
  tail_value=${rest:$sep}
  parse_value "$tail_value" || fail 'malformed YAML scalar'

  if (( stack_audio_map[-1] == 1 )) && [[ $key == capture ]]; then
    (( target_count++ ))
    if [[ $scalar_kind == plain && ${scalar_token:l} == true ]]; then
      target_good=1
      replacement_line=$li
      replacement_start=$((indent + sep + scalar_start - 1))
      replacement_length=${#scalar_token}
    elif [[ $scalar_kind == plain && ${scalar_token:l} == false ]]; then
      fail 'audio.capture is already false'
    else
      fail 'audio.capture must be the boolean true'
    fi
  fi
  if [[ $scalar_kind == empty ]]; then
    stack_pending[-1]=1
    stack_pending_key[-1]=$key
  fi
done

(( target_count == 1 && target_good == 1 )) || fail 'audio.capture is missing or is not a boolean true'

output=''
for (( li=1; li <= ${#raw_lines}; li++ )); do
  line_out=${raw_lines[li]}
  if (( li == replacement_line )); then
    start=$((replacement_start+1))
    prefix=${line_out:0:$((start-1))}
    suffix=${line_out:$((start+replacement_length-1))}
    line_out="${prefix}false${suffix}"
  fi
  output+="$line_out"
  (( line_terminated[li] == 1 )) && output+=$'\n'
done

tmp=''
cleanup() {
  if [[ -n $tmp && -e $tmp ]]; then rm -f "$tmp"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
tmp=$(mktemp "${root}/.recording.yaml.XXXXXX")
(( $? == 0 )) || fail 'could not create temporary file'
print -rn -- "$output" > "$tmp"
(( $? == 0 )) || fail 'could not write temporary file'
mv -f "$tmp" "$file"
(( $? == 0 )) || fail 'could not replace recording.yaml'
tmp=''
trap - EXIT HUP INT TERM
exit 0
