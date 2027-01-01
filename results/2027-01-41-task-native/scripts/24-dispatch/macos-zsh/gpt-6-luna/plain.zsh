#!/bin/zsh -f
# Validate gate.jsonl and groups.json completely before atomically publishing route.json.

emulate -L zsh
setopt multibyte

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# != 1 )); then
  fail 'expected exactly one argument: ROOT'
fi
ROOT=$1
[[ -n $ROOT ]] || fail 'ROOT must not be empty'
[[ $ROOT == /* ]] || ROOT="./$ROOT"
[[ -d $ROOT && ! -L $ROOT ]] || fail 'ROOT must be a directory without a symbolic link'
GATE="$ROOT/gate.jsonl"
GROUPS="$ROOT/groups.json"
ROUTE="$ROOT/route.json"
[[ -f $GATE && ! -L $GATE ]] || fail 'gate.jsonl must be a regular file without a symbolic link'
[[ -f $GROUPS && ! -L $GROUPS ]] || fail 'groups.json must be a regular file without a symbolic link'
if [[ -e $ROUTE || -L $ROUTE ]]; then
  [[ -f $ROUTE && ! -L $ROUTE ]] || fail 'route.json must be a regular file without a symbolic link'
fi

# The parser operates on a Zsh multibyte string. P and N are character offsets.
J=''
P=1
N=0
PS_TEXT=''
PS_CP=''

ws() {
  local c
  while (( P <= N )); do
    c=${J[P]}
    case $c in
      ' '|$'\t'|$'\r'|$'\n') (( P++ )) ;;
      *) break ;;
    esac
  done
}

# Reads one JSON string. PS_TEXT contains decoded text where representable in
# shell strings; PS_CP is a comma-separated sequence of fixed-width scalars.
parse_string() {
  local c esc h1 h2 h3 h4 cp cp2 ch digits
  PS_TEXT=''
  PS_CP=''
  (( P <= N )) && [[ ${J[P]} == '"' ]] || return 1
  (( P++ ))
  while (( P <= N )); do
    c=${J[P]}
    (( P++ ))
    if [[ $c == '"' ]]; then
      return 0
    fi
    if [[ $c == '\' ]]; then
      (( P <= N )) || return 1
      esc=${J[P]}
      (( P++ ))
      case $esc in
        '"') cp=34 ;;
        '\') cp=92 ;;
        '/') cp=47 ;;
        b) cp=8 ;;
        f) cp=12 ;;
        n) cp=10 ;;
        r) cp=13 ;;
        t) cp=9 ;;
        u)
          (( P + 3 <= N )) || return 1
          h1=${J[P]}; h2=${J[P+1]}; h3=${J[P+2]}; h4=${J[P+3]}
          [[ $h1$h2$h3$h4 == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
          cp=$(( 16#$h1$h2$h3$h4 ))
          (( P += 4 ))
          if (( cp >= 0xD800 && cp <= 0xDBFF )); then
            (( P + 5 <= N )) || return 1
            [[ ${J[P]} == '\' && ${J[P+1]} == u ]] || return 1
            h1=${J[P+2]}; h2=${J[P+3]}; h3=${J[P+4]}; h4=${J[P+5]}
            [[ $h1$h2$h3$h4 == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
            cp2=$(( 16#$h1$h2$h3$h4 ))
            (( cp2 >= 0xDC00 && cp2 <= 0xDFFF )) || return 1
            (( P += 6 ))
            cp=$(( 0x10000 + ((cp - 0xD800) << 10) + cp2 - 0xDC00 ))
          elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
            return 1
          fi
          ;;
        *) return 1 ;;
      esac
      printf -v digits '%06X' $cp
      [[ -n $PS_CP ]] && PS_CP+=','
      PS_CP+=$digits
      if (( cp != 0 )); then
        printf -v ch '%b' "\\U$(printf '%08X' $cp)" || return 1
        PS_TEXT+=$ch
      else
        PS_TEXT+='?'
      fi
    else
      printf -v cp '%d' "'$c" || return 1
      (( cp >= 0x20 && cp <= 0x10FFFF && (cp < 0xD800 || cp > 0xDFFF) )) || return 1
      printf -v ch '%b' "\\U$(printf '%08X' $cp)" || return 1
      [[ $ch == "$c" ]] || return 1
      printf -v digits '%06X' $cp
      [[ -n $PS_CP ]] && PS_CP+=','
      PS_CP+=$digits
      PS_TEXT+=$c
    fi
  done
  return 1
}

parse_number() {
  local c
  (( P <= N )) || return 1
  [[ ${J[P]} == '-' ]] && (( P++ ))
  (( P <= N )) || return 1
  c=${J[P]}
  if [[ $c == '0' ]]; then
    (( P++ ))
    if (( P <= N )) && [[ ${J[P]} == [0-9] ]]; then return 1; fi
  elif [[ $c == [1-9] ]]; then
    (( P++ ))
    while (( P <= N )) && [[ ${J[P]} == [0-9] ]]; do (( P++ )); done
  else
    return 1
  fi
  if (( P <= N )) && [[ ${J[P]} == '.' ]]; then
    (( P++ ))
    (( P <= N )) && [[ ${J[P]} == [0-9] ]] || return 1
    while (( P <= N )) && [[ ${J[P]} == [0-9] ]]; do (( P++ )); done
  fi
  if (( P <= N )) && [[ ${J[P]} == [eE] ]]; then
    (( P++ ))
    if (( P <= N )) && [[ ${J[P]} == [+-] ]]; then (( P++ )); fi
    (( P <= N )) && [[ ${J[P]} == [0-9] ]] || return 1
    while (( P <= N )) && [[ ${J[P]} == [0-9] ]]; do (( P++ )); done
  fi
  return 0
}

skip_value() {
  local c key
  ws
  (( P <= N )) || return 1
  c=${J[P]}
  case $c in
    '"') parse_string || return 1 ;;
    '{')
      (( P++ )); ws
      if (( P <= N )) && [[ ${J[P]} == '}' ]]; then (( P++ )); return 0; fi
      while true; do
        parse_string || return 1
        ws; (( P <= N )) && [[ ${J[P]} == ':' ]] || return 1
        (( P++ )); skip_value || return 1; ws
        (( P <= N )) || return 1
        if [[ ${J[P]} == '}' ]]; then (( P++ )); return 0; fi
        [[ ${J[P]} == ',' ]] || return 1
        (( P++ )); ws
      done
      ;;
    '[')
      (( P++ )); ws
      if (( P <= N )) && [[ ${J[P]} == ']' ]]; then (( P++ )); return 0; fi
      while true; do
        skip_value || return 1; ws
        (( P <= N )) || return 1
        if [[ ${J[P]} == ']' ]]; then (( P++ )); return 0; fi
        [[ ${J[P]} == ',' ]] || return 1
        (( P++ )); ws
      done
      ;;
    t) [[ ${J[P,P+3]} == true ]] || return 1; (( P += 4 )) ;;
    f) [[ ${J[P,P+4]} == false ]] || return 1; (( P += 5 )) ;;
    n) [[ ${J[P,P+3]} == null ]] || return 1; (( P += 4 )) ;;
    '-'|[0-9]) parse_number || return 1 ;;
    *) return 1 ;;
  esac
  return 0
}

parse_result_payload() {
  local c key isobj=0
  RESULT_OBJECT=0
  READY_FOUND=0
  READY_TRUE=0
  ws
  (( P <= N )) || return 1
  [[ ${J[P]} == '{' ]] || { skip_value; return $?; }
  RESULT_OBJECT=1
  (( P++ )); ws
  if (( P <= N )) && [[ ${J[P]} == '}' ]]; then (( P++ )); return 0; fi
  while true; do
    parse_string || return 1
    key=$PS_TEXT
    ws; (( P <= N )) && [[ ${J[P]} == ':' ]] || return 1
    (( P++ )); ws
    if [[ $key == ready ]]; then
      READY_FOUND=1
      if (( P <= N )) && [[ ${J[P]} == 't' ]]; then
        [[ ${J[P,P+3]} == true ]] || return 1
        READY_TRUE=1; (( P += 4 ))
      elif (( P <= N )) && [[ ${J[P]} == 'f' ]]; then
        [[ ${J[P,P+4]} == false ]] || return 1
        READY_TRUE=0; (( P += 5 ))
      else
        READY_TRUE=0
        skip_value || return 1
      fi
    else
      skip_value || return 1
    fi
    ws; (( P <= N )) || return 1
    if [[ ${J[P]} == '}' ]]; then (( P++ )); return 0; fi
    [[ ${J[P]} == ',' ]] || return 1
    (( P++ )); ws
  done
}

parse_gate_record() {
  local key
  G_KIND=''; G_HAVE_LOG=0; G_HAVE_PROGRESS=0; G_HAVE_RESULT=0
  G_RESULT_OBJECT=0; G_READY_FOUND=0; G_READY_TRUE=0
  ws; (( P <= N )) && [[ ${J[P]} == '{' ]] || return 1
  (( P++ )); ws
  if (( P <= N )) && [[ ${J[P]} == '}' ]]; then (( P++ )); return 0; fi
  while true; do
    parse_string || return 1
    key=$PS_TEXT
    ws; (( P <= N )) && [[ ${J[P]} == ':' ]] || return 1
    (( P++ )); ws
    case $key in
      kind)
        parse_string || return 1
        G_KIND=$PS_TEXT
        ;;
      log)
        G_HAVE_LOG=1; skip_value || return 1
        ;;
      progress)
        G_HAVE_PROGRESS=1; skip_value || return 1
        ;;
      result)
        G_HAVE_RESULT=1
        parse_result_payload || return 1
        G_RESULT_OBJECT=$RESULT_OBJECT; G_READY_FOUND=$READY_FOUND; G_READY_TRUE=$READY_TRUE
        ;;
      *) skip_value || return 1 ;;
    esac
    ws; (( P <= N )) || return 1
    if [[ ${J[P]} == '}' ]]; then (( P++ )); return 0; fi
    [[ ${J[P]} == ',' ]] || return 1
    (( P++ )); ws
  done
}

NAMES=()
parse_member() {
  local key enabled=0 enabled_found=0 primary=0 primary_found=0 primary_bool=0 name='' name_found=0 name_string=0
  ws; (( P <= N )) && [[ ${J[P]} == '{' ]] || return 1
  (( P++ )); ws
  if (( P <= N )) && [[ ${J[P]} == '}' ]]; then (( P++ )); return 1; fi
  while true; do
    parse_string || return 1
    key=$PS_TEXT
    ws; (( P <= N )) && [[ ${J[P]} == ':' ]] || return 1
    (( P++ )); ws
    case $key in
      enabled)
        enabled_found=1
        if (( P <= N )) && [[ ${J[P]} == 't' ]]; then
          [[ ${J[P,P+3]} == true ]] || return 1
          enabled=1; (( P += 4 ))
        elif (( P <= N )) && [[ ${J[P]} == 'f' ]]; then
          [[ ${J[P,P+4]} == false ]] || return 1
          enabled=0; (( P += 5 ))
        else
          return 1
        fi
        ;;
      primary)
        primary_found=1
        if (( P <= N )) && [[ ${J[P]} == 't' ]]; then
          [[ ${J[P,P+3]} == true ]] || return 1
          primary_bool=1; primary=1; (( P += 4 ))
        elif (( P <= N )) && [[ ${J[P]} == 'f' ]]; then
          [[ ${J[P,P+4]} == false ]] || return 1
          primary_bool=1; primary=0; (( P += 5 ))
        else
          primary_bool=0; skip_value || return 1
        fi
        ;;
      name)
        name_found=1
        if (( P <= N )) && [[ ${J[P]} == '"' ]]; then
          parse_string || return 1
          name_string=1; name=$PS_CP
        else
          name_string=0; skip_value || return 1
        fi
        ;;
      *) skip_value || return 1 ;;
    esac
    ws; (( P <= N )) || return 1
    if [[ ${J[P]} == '}' ]]; then (( P++ )); break; fi
    [[ ${J[P]} == ',' ]] || return 1
    (( P++ )); ws
  done
  (( enabled_found )) || return 1
  if (( enabled )); then
    (( primary_found && primary_bool && name_found && name_string )) || return 1
    [[ -n $name ]] || return 1
    (( primary )) && NAMES+=("$name")
  fi
  return 0
}

parse_members() {
  ws; (( P <= N )) && [[ ${J[P]} == '[' ]] || return 1
  (( P++ )); ws
  if (( P <= N )) && [[ ${J[P]} == ']' ]]; then (( P++ )); return 0; fi
  while true; do
    parse_member || return 1
    ws; (( P <= N )) || return 1
    if [[ ${J[P]} == ']' ]]; then (( P++ )); return 0; fi
    [[ ${J[P]} == ',' ]] || return 1
    (( P++ )); ws
  done
}

parse_group() {
  local key members_found=0
  ws; (( P <= N )) && [[ ${J[P]} == '{' ]] || return 1
  (( P++ )); ws
  if (( P <= N )) && [[ ${J[P]} == '}' ]]; then (( P++ )); return 1; fi
  while true; do
    parse_string || return 1
    key=$PS_TEXT
    ws; (( P <= N )) && [[ ${J[P]} == ':' ]] || return 1
    (( P++ )); ws
    if [[ $key == members ]]; then
      members_found=1; parse_members || return 1
    else
      skip_value || return 1
    fi
    ws; (( P <= N )) || return 1
    if [[ ${J[P]} == '}' ]]; then (( P++ )); break; fi
    [[ ${J[P]} == ',' ]] || return 1
    (( P++ )); ws
  done
  (( members_found ))
}

parse_groups() {
  ws; (( P <= N )) && [[ ${J[P]} == '[' ]] || return 1
  (( P++ )); ws
  if (( P <= N )) && [[ ${J[P]} == ']' ]]; then (( P++ )); return 0; fi
  while true; do
    parse_group || return 1
    ws; (( P <= N )) || return 1
    if [[ ${J[P]} == ']' ]]; then (( P++ )); return 0; fi
    [[ ${J[P]} == ',' ]] || return 1
    (( P++ )); ws
  done
}

# Read gate one physical line at a time. Strip CR only when it precedes LF.
gate_seen=0
gate_last_kind=''
exec 3< "$GATE" || fail 'cannot open gate.jsonl'
while true; do
  line=''
  IFS= read -r line <&3
  read_status=$?
  if (( read_status != 0 )) && [[ -z $line ]]; then break; fi
  if (( read_status == 0 )) && [[ $line == *$'\r' ]]; then line=${line%$'\r'}; fi
  J=$line; P=1; N=${#J}
  parse_gate_record || fail 'invalid gate.jsonl record'
  ws; (( P > N )) || fail 'trailing data in gate.jsonl record'
  case $G_KIND in
    log) (( G_HAVE_LOG )) || fail 'log record has no log payload'; (( gate_seen == 0 )) || fail 'record after final gate result' ;;
    progress) (( G_HAVE_PROGRESS )) || fail 'progress record has no progress payload'; (( gate_seen == 0 )) || fail 'record after final gate result' ;;
    result)
      (( G_HAVE_RESULT && G_RESULT_OBJECT && G_READY_FOUND && G_READY_TRUE )) || fail 'gate result.ready must be boolean true'
      (( gate_seen == 0 )) || fail 'multiple gate result records'
      gate_seen=1; gate_last_kind=result
      ;;
    *) fail 'unknown or disallowed gate kind' ;;
  esac
  if (( read_status != 0 )); then break; fi
done
exec 3<&-
(( gate_seen == 1 && gate_last_kind == result )) || fail 'gate.jsonl has no final result record'

# Reassemble groups.json without losing spaces; an added final LF is JSON whitespace.
exec 4< "$GROUPS" || fail 'cannot open groups.json'
group_text=''
while true; do
  line=''
  IFS= read -r line <&4
  read_status=$?
  if (( read_status != 0 )) && [[ -z $line ]]; then break; fi
  group_text+="$line"$'\n'
  if (( read_status != 0 )); then break; fi
done
exec 4<&-
J=$group_text; P=1; N=${#J}
parse_groups || fail 'invalid groups.json'
ws; (( P > N )) || fail 'trailing data in groups.json'

# Deduplicate canonical scalar sequences, then require exactly two distinct names.
unique=()
for name in "${NAMES[@]}"; do
  found=0
  for prior in "${unique[@]}"; do
    [[ $name == "$prior" ]] && { found=1; break; }
  done
  (( found )) || unique+=("$name")
done
(( ${#unique[@]} == 2 )) || fail 'expected exactly two distinct enabled primary names'

# Compare canonical fixed-width hexadecimal scalar sequences numerically.
scalar_less() {
  local left=$1 right=$2 i lv rv
  local -a la ra
  IFS=, read -rA la <<< "$left"
  IFS=, read -rA ra <<< "$right"
  local lim=${#la}
  (( ${#ra} < lim )) && lim=${#ra}
  for (( i=1; i<=lim; i++ )); do
    lv=$(( 16#${la[i]} )); rv=$(( 16#${ra[i]} ))
    (( lv < rv )) && return 0
    (( lv > rv )) && return 1
  done
  (( ${#la} < ${#ra} ))
}
if scalar_less "${unique[2]}" "${unique[1]}"; then
  swap=${unique[1]}; unique[1]=${unique[2]}; unique[2]=$swap
fi

json_quote_cp() {
  local seq=$1 hex cp ch
  local -a scalars
  IFS=, read -rA scalars <<< "$seq"
  REPLY='"'
  for hex in "${scalars[@]}"; do
    cp=$(( 16#$hex ))
    if (( cp == 0 )); then
      REPLY+='\u0000'
    elif (( cp == 8 )); then
      REPLY+='\b'
    elif (( cp == 9 )); then
      REPLY+='\t'
    elif (( cp == 10 )); then
      REPLY+='\n'
    elif (( cp == 12 )); then
      REPLY+='\f'
    elif (( cp == 13 )); then
      REPLY+='\r'
    elif (( cp == 34 )); then
      REPLY+='\"'
    elif (( cp == 92 )); then
      REPLY+='\\'
    elif (( cp < 32 )); then
      printf -v ch '\\u%04X' $cp
      REPLY+=$ch
    else
      printf -v ch '%b' "\\U$(printf '%08X' $cp)" || return 1
      REPLY+=$ch
    fi
  done
  REPLY+='"'
}
json_quote_cp "${unique[1]}" || fail 'cannot encode output name'
out1=$REPLY
json_quote_cp "${unique[2]}" || fail 'cannot encode output name'
out2=$REPLY
OUTPUT="[$out1,$out2]"

# No target changes occur until every input has passed validation.
tmp=''
cleanup() {
  if [[ -n $tmp && -e $tmp ]]; then rm -f "$tmp"; fi
}
trap cleanup EXIT HUP INT TERM
tmp=$(mktemp "$ROOT/.route.json.XXXXXXXX") || fail 'cannot create output file'
print -r -- "$OUTPUT" > "$tmp" || fail 'cannot write output file'
mv -f "$tmp" "$ROUTE" || fail 'cannot publish route.json'
tmp=''
trap - EXIT HUP INT TERM
exit 0
