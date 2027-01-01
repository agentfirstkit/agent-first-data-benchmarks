#!/bin/zsh
# Reconcile ROOT/ticket.json using only zsh builtins plus macOS file utilities.

emulate -L zsh
setopt NO_UNSET

fail() {
  print -u2 -r -- "solution.zsh: $*"
  exit 1
}

if (( $# < 1 )); then
  fail 'usage: solution.zsh ROOT'
fi
root=$1
case "$root" in
  /*) ;;
  *) root="./$root";;
esac
if [[ ! -d "$root" ]]; then
  fail 'ROOT is not a directory'
fi

ticket="$root/ticket.json"
if [[ ! -f "$ticket" || -L "$ticket" ]]; then
  fail 'ticket.json is not a regular file'
fi

# JSON parser state. Positions are zsh character offsets so valid UTF-8 bytes
# outside the replaced token are retained verbatim when the document is rebuilt.
j_data=''
j_len=0
j_pos=1
j_err=0
j_type=''
j_bool=''
j_start=0
j_end=0
j_ascii=0
j_text=''
j_str_ascii=0
j_string=''
j_string_start=0
j_string_end=0

j_skip_ws() {
  local ch
  while (( j_pos <= j_len )); do
    ch=${j_data[j_pos]}
    case "$ch" in
      ' '|$'\t'|$'\r'|$'\n') (( j_pos += 1 ));;
      *) break;;
    esac
  done
}

j_parse_string() {
  local ch esc hex h code low i out ascii token_start
  j_string=''
  j_str_ascii=1
  j_string_start=$j_pos
  if [[ ${j_data[j_pos]} != '"' ]]; then j_err=1; return; fi
  (( j_pos += 1 ))
  out=''
  ascii=1
  while (( j_pos <= j_len )); do
    ch=${j_data[j_pos]}
    if [[ $ch == '"' ]]; then
      (( j_pos += 1 ))
      j_string=$out
      j_str_ascii=$ascii
      j_string_end=$j_pos-1
      return
    fi
    if [[ $ch == [$'\x01'-$'\x1f'] ]]; then j_err=1; return; fi
    if [[ $ch == \\ ]]; then
      (( j_pos += 1 ))
      if (( j_pos > j_len )); then j_err=1; return; fi
      esc=${j_data[j_pos]}
      case "$esc" in
        '"'|\\|/) out+=$esc; (( j_pos += 1 ));;
        b) out+=$'\b'; (( j_pos += 1 ));;
        f) out+=$'\f'; (( j_pos += 1 ));;
        n) out+=$'\n'; (( j_pos += 1 ));;
        r) out+=$'\r'; (( j_pos += 1 ));;
        t) out+=$'\t'; (( j_pos += 1 ));;
        u)
          (( j_pos += 1 ))
          hex=''
          for i in 1 2 3 4; do
            if (( j_pos > j_len )); then j_err=1; return; fi
            h=${j_data[j_pos]}
            case "$h" in [0-9a-fA-F]) hex+=$h;; *) j_err=1; return;; esac
            (( j_pos += 1 ))
          done
          code=$(( 16#$hex ))
          if (( code >= 0xd800 && code <= 0xdbff )); then
            if (( j_pos + 5 > j_len )) || [[ ${j_data[j_pos]} != \\ || ${j_data[$((j_pos + 1))]} != u ]]; then j_err=1; return; fi
            (( j_pos += 2 ))
            hex=''
            for i in 1 2 3 4; do
              h=${j_data[j_pos]}
              case "$h" in [0-9a-fA-F]) hex+=$h;; *) j_err=1; return;; esac
              (( j_pos += 1 ))
            done
            low=$(( 16#$hex ))
            if (( low < 0xdc00 || low > 0xdfff )); then j_err=1; return; fi
            ascii=0
          elif (( code >= 0xdc00 && code <= 0xdfff )); then
            j_err=1
            return
          elif (( code <= 0x7f )); then
            if (( code == 0 )); then
              # NUL cannot occur in a shell variable and cannot match a required key/value.
              ascii=0
            else
              printf -v ch '%b' "\\u$hex"
              out+=$ch
            fi
          else
            ascii=0
          fi
          ;;
        *) j_err=1; return;;
      esac
    else
      if [[ $ch != [[:ascii:]] ]]; then ascii=0; fi
      out+=$ch
      (( j_pos += 1 ))
    fi
  done
  j_err=1
}

j_parse_value() {
  local ch start typ bool text asc st en i lit digit lit_len
  j_skip_ws
  if (( j_err )); then return; fi
  if (( j_pos > j_len )); then j_err=1; return; fi
  start=$j_pos
  ch=${j_data[j_pos]}
  typ=''; bool=''; text=''; asc=0
  case "$ch" in
    '"')
      j_parse_string
      if (( j_err )); then return; fi
      typ=string; text=$j_string; asc=$j_str_ascii; st=$j_string_start; en=$j_string_end
      ;;
    '{')
      j_parse_object_generic
      if (( j_err )); then return; fi
      typ=object; st=$start; en=$((j_pos - 1))
      ;;
    '[')
      j_parse_array
      if (( j_err )); then return; fi
      typ=array; st=$start; en=$((j_pos - 1))
      ;;
    t|f)
      if [[ $ch == t ]]; then lit=true; bool=true; else lit=false; bool=false; fi
      lit_len=${#lit}
      for (( i=1; i<=lit_len; i++ )); do
        if (( j_pos + i - 1 > j_len )) || [[ ${j_data[$((j_pos + i - 1))]} != ${lit[i]} ]]; then j_err=1; return; fi
      done
      (( j_pos += lit_len )); typ=boolean; st=$start; en=$((j_pos - 1))
      ;;
    n)
      lit=null
      for i in 1 2 3 4; do
        if (( j_pos + i - 1 > j_len )) || [[ ${j_data[$((j_pos + i - 1))]} != ${lit[i]} ]]; then j_err=1; return; fi
      done
      (( j_pos += 4 )); typ=null; st=$start; en=$((j_pos - 1))
      ;;
    -|[0-9])
      if [[ $ch == '-' ]]; then
        (( j_pos += 1 ))
        if (( j_pos > j_len )) || [[ ${j_data[j_pos]} != [0-9] ]]; then j_err=1; return; fi
      fi
      if [[ ${j_data[j_pos]} == '0' ]]; then
        (( j_pos += 1 ))
        if (( j_pos <= j_len )) && [[ ${j_data[j_pos]} == [0-9] ]]; then j_err=1; return; fi
      else
        if [[ ${j_data[j_pos]} != [1-9] ]]; then j_err=1; return; fi
        while (( j_pos <= j_len )) && [[ ${j_data[j_pos]} == [0-9] ]]; do (( j_pos += 1 )); done
      fi
      if (( j_pos <= j_len )) && [[ ${j_data[j_pos]} == '.' ]]; then
        (( j_pos += 1 ))
        if (( j_pos > j_len )) || [[ ${j_data[j_pos]} != [0-9] ]]; then j_err=1; return; fi
        while (( j_pos <= j_len )) && [[ ${j_data[j_pos]} == [0-9] ]]; do (( j_pos += 1 )); done
      fi
      if (( j_pos <= j_len )) && [[ ${j_data[j_pos]} == [eE] ]]; then
        (( j_pos += 1 ))
        if (( j_pos <= j_len )) && [[ ${j_data[j_pos]} == [+\-] ]]; then (( j_pos += 1 )); fi
        if (( j_pos > j_len )) || [[ ${j_data[j_pos]} != [0-9] ]]; then j_err=1; return; fi
        while (( j_pos <= j_len )) && [[ ${j_data[j_pos]} == [0-9] ]]; do (( j_pos += 1 )); done
      fi
      typ=number; st=$start; en=$((j_pos - 1))
      ;;
    *) j_err=1; return;;
  esac
  j_type=$typ; j_bool=$bool; j_text=$text; j_ascii=$asc; j_start=$st; j_end=$en
}

j_parse_object_generic() {
  local ch key_ascii
  (( j_pos += 1 ))
  j_skip_ws
  if (( j_pos <= j_len )) && [[ ${j_data[j_pos]} == '}' ]]; then (( j_pos += 1 )); return; fi
  while (( ! j_err )); do
    j_skip_ws
    if (( j_err )) || [[ ${j_data[j_pos]} != '"' ]]; then j_err=1; return; fi
    j_parse_string
    if (( j_err )); then return; fi
    j_skip_ws
    if (( j_pos > j_len )) || [[ ${j_data[j_pos]} != ':' ]]; then j_err=1; return; fi
    (( j_pos += 1 ))
    j_parse_value
    if (( j_err )); then return; fi
    j_skip_ws
    if (( j_pos > j_len )); then j_err=1; return; fi
    ch=${j_data[j_pos]}
    if [[ $ch == '}' ]]; then (( j_pos += 1 )); return; fi
    if [[ $ch != ',' ]]; then j_err=1; return; fi
    (( j_pos += 1 ))
  done
}

j_parse_array() {
  local ch
  (( j_pos += 1 ))
  j_skip_ws
  if (( j_pos <= j_len )) && [[ ${j_data[j_pos]} == ']' ]]; then (( j_pos += 1 )); return; fi
  while (( ! j_err )); do
    j_parse_value
    if (( j_err )); then return; fi
    j_skip_ws
    if (( j_pos > j_len )); then j_err=1; return; fi
    ch=${j_data[j_pos]}
    if [[ $ch == ']' ]]; then (( j_pos += 1 )); return; fi
    if [[ $ch != ',' ]]; then j_err=1; return; fi
    (( j_pos += 1 ))
  done
}

# Parse a document whose top-level object contains fields relevant to mode.
j_parse_root() {
  local mode=$1 ch key key_ascii value_type value_bool value_text value_ascii value_start value_end
  j_pos=1; j_err=0
  j_skip_ws
  if (( j_pos > j_len )) || [[ ${j_data[j_pos]} != '{' ]]; then j_err=1; return; fi
  (( j_pos += 1 ))
  j_skip_ws
  if (( j_pos <= j_len )) && [[ ${j_data[j_pos]} == '}' ]]; then (( j_pos += 1 )); else
    while (( ! j_err )); do
      j_skip_ws
      if (( j_pos > j_len )) || [[ ${j_data[j_pos]} != '"' ]]; then j_err=1; return; fi
      j_parse_string
      if (( j_err )); then return; fi
      key=$j_string; key_ascii=$j_str_ascii
      j_skip_ws
      if (( j_pos > j_len )) || [[ ${j_data[j_pos]} != ':' ]]; then j_err=1; return; fi
      (( j_pos += 1 ))
      j_parse_value
      if (( j_err )); then return; fi
      value_type=$j_type; value_bool=$j_bool; value_text=$j_text; value_ascii=$j_ascii
      value_start=$j_start; value_end=$j_end
      if (( key_ascii )); then
        if [[ $mode == ticket && $key == phase ]]; then
          t_phase_seen=1; t_phase_type=$value_type; t_phase_text=$value_text; t_phase_ascii=$value_ascii
          t_phase_start=$value_start; t_phase_end=$value_end
        elif [[ $mode == ticket && $key == acknowledged ]]; then
          t_ack_seen=1; t_ack_type=$value_type; t_ack_bool=$value_bool
        elif [[ $mode == signals && $key == critical ]]; then
          s_critical_seen=1; s_critical_type=$value_type; s_critical_bool=$value_bool
        elif [[ $mode == signals && $key == muted ]]; then
          s_muted_seen=1; s_muted_type=$value_type; s_muted_bool=$value_bool
        elif [[ $mode == down && $key == down ]]; then
          d_down_seen=1; d_down_type=$value_type; d_down_bool=$value_bool
        fi
      fi
      j_skip_ws
      if (( j_pos > j_len )); then j_err=1; return; fi
      ch=${j_data[j_pos]}
      if [[ $ch == '}' ]]; then (( j_pos += 1 )); break; fi
      if [[ $ch != ',' ]]; then j_err=1; return; fi
      (( j_pos += 1 ))
    done
  fi
  j_skip_ws
  if (( j_err )) || (( j_pos <= j_len )); then j_err=1; return; fi
}

load_and_parse() {
  local file_name=$1 mode=$2 read_status
  if [[ ! -f "$file_name" || -L "$file_name" ]]; then fail "required input is not a regular file: $file_name"; fi
  if ! iconv -f UTF-8 -t UTF-8 "$file_name" >/dev/null 2>&1; then fail "invalid UTF-8 in: $file_name"; fi
  j_data=''
  IFS= read -r -d '' j_data < "$file_name"
  read_status=$?
  if (( read_status != 1 )); then fail "cannot read valid JSON from: $file_name"; fi
  j_len=${#j_data}
  j_parse_root "$mode"
  if (( j_err )); then fail "malformed JSON in: $file_name"; fi
}

# Ticket is parsed first; closed tickets require no other input files.
t_phase_seen=0; t_phase_type=''; t_phase_text=''; t_phase_ascii=0; t_phase_start=0; t_phase_end=0
t_ack_seen=0; t_ack_type=''; t_ack_bool=''
load_and_parse "$ticket" ticket
if (( ! t_phase_seen )) || [[ $t_phase_type != string || $t_phase_ascii != 1 ]]; then
  fail 'ticket phase must be a string'
fi
phase=$t_phase_text
ticket_data=$j_data
if [[ $phase == closed ]]; then exit 0; fi
if [[ $phase != open && $phase != paged ]]; then fail 'ticket phase must be open, paged, or closed'; fi

signals_file="$root/signals.json"
s_critical_seen=0; s_critical_type=''; s_critical_bool=''
s_muted_seen=0; s_muted_type=''; s_muted_bool=''
load_and_parse "$signals_file" signals
if (( ! s_critical_seen || ! s_muted_seen )) || [[ $s_critical_type != boolean || $s_muted_type != boolean ]]; then
  fail 'signals.json requires boolean critical and muted fields'
fi

if [[ $s_muted_bool == true ]]; then
  target=open
elif [[ $s_critical_bool == true ]]; then
  target=paged
else
  east="$root/east.json"; west="$root/west.json"
  d_down_seen=0; d_down_type=''; d_down_bool=''
  load_and_parse "$east" down
  if (( ! d_down_seen )) || [[ $d_down_type != boolean ]]; then fail 'east.json requires boolean down'; fi
  east_down=$d_down_bool
  d_down_seen=0; d_down_type=''; d_down_bool=''
  load_and_parse "$west" down
  if (( ! d_down_seen )) || [[ $d_down_type != boolean ]]; then fail 'west.json requires boolean down'; fi
  west_down=$d_down_bool
  if [[ $east_down == true && $west_down == true ]]; then target=paged; else target=open; fi
fi

if [[ $phase == paged && $target == open ]]; then
  if (( ! t_ack_seen )) || [[ $t_ack_type != boolean || $t_ack_bool != true ]]; then
    fail 'changing paged to open requires acknowledged: true'
  fi
fi
if [[ $phase == $target ]]; then exit 0; fi

# Replace exactly the phase string token; all other input characters are retained.
updated="${ticket_data[1,$((t_phase_start - 1))]}\"$target\"${ticket_data[$((t_phase_end + 1)),-1]}"
tmpfile=''
cleanup() {
  if [[ -n $tmpfile && -e $tmpfile ]]; then rm -f -- "$tmpfile"; fi
}
trap cleanup EXIT
trap 'cleanup; exit 1' HUP INT TERM
if ! tmpfile=$(mktemp "$root/.ticket-reconcile.XXXXXXXX"); then fail 'cannot create temporary file'; fi
if ! print -rn -- "$updated" > "$tmpfile"; then fail 'cannot write updated ticket'; fi
if ! mv -f -- "$tmpfile" "$ticket"; then fail 'cannot replace ticket.json'; fi
tmpfile=''
exit 0
