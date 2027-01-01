#!/bin/zsh
emulate -L zsh
export LC_ALL=C

fail() {
  print -u2 -r -- "solution.zsh: $*"
  exit 1
}

if (( $# < 1 )); then
  fail "ROOT argument required"
fi
ROOT="${1:A}"
[[ -d "$ROOT" ]] || fail "ROOT is not a directory"

TICKET="$ROOT/ticket.json"
SIGNALS="$ROOT/signals.json"
EAST="$ROOT/east.json"
WEST="$ROOT/west.json"
[[ -f "$TICKET" ]] || fail "missing ticket.json"

# A root-object read validates the complete ticket before any decision.
afdata read "$TICKET" --require-type object --raw >/dev/null || fail "invalid ticket.json"
afdata read "$TICKET" /phase --require-type string --raw >/dev/null || fail "ticket phase must be a string"

is_closed=$(afdata bool equals "$TICKET" /phase --equals-json '"closed"' --raw) || fail "cannot read ticket phase"
[[ "$is_closed" == true ]] && exit 0
is_open=$(afdata bool equals "$TICKET" /phase --equals-json '"open"' --raw) || fail "cannot read ticket phase"
is_paged=$(afdata bool equals "$TICKET" /phase --equals-json '"paged"' --raw) || fail "cannot read ticket phase"
if [[ "$is_open" != true && "$is_paged" != true ]]; then
  fail "ticket phase must be open, paged, or closed"
fi

[[ -f "$SIGNALS" ]] || fail "missing signals.json"
afdata read "$SIGNALS" --require-type object --raw >/dev/null || fail "invalid signals.json"
afdata read "$SIGNALS" /critical --require-type boolean --raw >/dev/null || fail "signals.critical must be a boolean"
afdata read "$SIGNALS" /muted --require-type boolean --raw >/dev/null || fail "signals.muted must be a boolean"
critical=$(afdata bool equals "$SIGNALS" /critical --equals-json true --raw) || fail "cannot read signals.critical"
muted=$(afdata bool equals "$SIGNALS" /muted --equals-json true --raw) || fail "cannot read signals.muted"

if [[ "$muted" == true ]]; then
  target=open
elif [[ "$critical" == true ]]; then
  target=paged
else
  [[ -f "$EAST" ]] || fail "missing east.json"
  [[ -f "$WEST" ]] || fail "missing west.json"
  afdata read "$EAST" --require-type object --raw >/dev/null || fail "invalid east.json"
  afdata read "$WEST" --require-type object --raw >/dev/null || fail "invalid west.json"
  afdata read "$EAST" /down --require-type boolean --raw >/dev/null || fail "east.down must be a boolean"
  afdata read "$WEST" /down --require-type boolean --raw >/dev/null || fail "west.down must be a boolean"
  east_down=$(afdata bool equals "$EAST" /down --equals-json true --raw) || fail "cannot read east.down"
  west_down=$(afdata bool equals "$WEST" /down --equals-json true --raw) || fail "cannot read west.down"
  if [[ "$east_down" == true && "$west_down" == true ]]; then
    target=paged
  else
    target=open
  fi
fi

if [[ "$is_paged" == true && "$target" == open ]]; then
  afdata read "$TICKET" /acknowledged --require-type boolean --raw >/dev/null || fail "ticket.acknowledged must be a boolean true"
  acknowledged=$(afdata bool equals "$TICKET" /acknowledged --equals-json true --raw) || fail "cannot read ticket.acknowledged"
  [[ "$acknowledged" == true ]] || fail "ticket must be acknowledged before paging clears"
fi

if { [[ "$is_open" == true && "$target" == open ]] || [[ "$is_paged" == true && "$target" == paged ]]; }; then
  exit 0
fi

# Read original bytes with a sentinel so trailing line endings remain intact.
DOC="$(cat "$TICKET"; rc=$?; (( rc == 0 )) || exit $rc; printf '\001')" || fail "cannot read ticket.json"
[[ "$DOC" == *$'\001' ]] || fail "cannot preserve ticket.json bytes"
DOC="${DOC%$'\001'}"
DOC_LEN=${#DOC}
POS=1

skip_ws() {
  local ch
  while (( POS <= DOC_LEN )); do
    ch="${DOC[$POS]}"
    case "$ch" in
      ' '|$'\t'|$'\r'|$'\n') (( POS += 1 ));;
      *) break;;
    esac
  done
}

parse_string() {
  local ch esc hex code decoded_char j
  [[ "${DOC[$POS]}" == '"' ]] || return 1
  (( POS += 1 ))
  DECODED=''
  while (( POS <= DOC_LEN )); do
    ch="${DOC[$POS]}"
    if [[ "$ch" == '"' ]]; then
      (( POS += 1 ))
      return 0
    elif [[ "$ch" == $'\\' ]]; then
      (( POS += 1 ))
      esc="${DOC[$POS]}"
      (( POS += 1 ))
      case "$esc" in
        '"'|$'\\'|'/') DECODED+="$esc";;
        b) DECODED+=$'\b';;
        f) DECODED+=$'\f';;
        n) DECODED+=$'\n';;
        r) DECODED+=$'\r';;
        t) DECODED+=$'\t';;
        u)
          hex="${DOC[$POS]}${DOC[$((POS + 1))]}${DOC[$((POS + 2))]}${DOC[$((POS + 3))]}"
          (( POS += 4 ))
          code=$(( 16#$hex ))
          if (( code >= 32 && code <= 127 )); then
            printf -v decoded_char '%b' "\\u${hex}"
            DECODED+="$decoded_char"
          else
            DECODED+='#'
          fi
          ;;
        *) return 1;;
      esac
    else
      DECODED+="$ch"
      (( POS += 1 ))
    fi
  done
  return 1
}

skip_value() {
  local ch depth
  ch="${DOC[$POS]}"
  if [[ "$ch" == '"' ]]; then
    parse_string || return 1
    return 0
  fi
  if [[ "$ch" == '{' || "$ch" == '[' ]]; then
    depth=0
    while (( POS <= DOC_LEN )); do
      ch="${DOC[$POS]}"
      if [[ "$ch" == '"' ]]; then
        parse_string || return 1
      elif [[ "$ch" == '{' || "$ch" == '[' ]]; then
        (( depth += 1, POS += 1 ))
      elif [[ "$ch" == '}' || "$ch" == ']' ]]; then
        (( depth -= 1, POS += 1 ))
        (( depth == 0 )) && return 0
      else
        (( POS += 1 ))
      fi
    done
    return 1
  fi
  while (( POS <= DOC_LEN )); do
    ch="${DOC[$POS]}"
    case "$ch" in
      ','|'}'|']'|' '|$'\t'|$'\r'|$'\n') break;;
      *) (( POS += 1 ));;
    esac
  done
  return 0
}

skip_ws
[[ "${DOC[$POS]}" == '{' ]] || fail "cannot locate ticket phase token"
(( POS += 1 ))
PHASE_START=0
PHASE_END=0
while true; do
  skip_ws
  [[ "${DOC[$POS]}" == '}' ]] && break
  parse_string || fail "cannot locate ticket phase token"
  KEY="$DECODED"
  skip_ws
  [[ "${DOC[$POS]}" == ':' ]] || fail "cannot locate ticket phase token"
  (( POS += 1 ))
  skip_ws
  VALUE_START=$POS
  if [[ "$KEY" == phase ]]; then
    PHASE_START=$VALUE_START
  fi
  skip_value || fail "cannot locate ticket phase token"
  if [[ "$KEY" == phase ]]; then
    PHASE_END=$(( POS - 1 ))
  fi
  skip_ws
  if [[ "${DOC[$POS]}" == ',' ]]; then
    (( POS += 1 ))
  else
    break
  fi
done
(( PHASE_START > 0 && PHASE_END >= PHASE_START )) || fail "cannot locate ticket phase token"

if (( PHASE_START > 1 )); then
  BEFORE="${DOC[1,$((PHASE_START - 1))]}"
else
  BEFORE=''
fi
if (( PHASE_END < DOC_LEN )); then
  AFTER="${DOC[$((PHASE_END + 1)),-1]}"
else
  AFTER=''
fi
if [[ "$target" == open ]]; then
  NEW_TOKEN='"open"'
else
  NEW_TOKEN='"paged"'
fi

TMP=''
cleanup() {
  if [[ -n "$TMP" && -e "$TMP" ]]; then
    rm -f "$TMP" >/dev/null 2>&1
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
TMP=$(mktemp "$ROOT/.ticket.XXXXXXXX") || fail "cannot create staged ticket"
cp -p "$TICKET" "$TMP" || fail "cannot stage ticket.json"
print -rn -- "${BEFORE}${NEW_TOKEN}${AFTER}" > "$TMP" || fail "cannot write staged ticket"
mv -f "$TMP" "$TICKET" || fail "cannot publish ticket.json"
TMP=''
exit 0
