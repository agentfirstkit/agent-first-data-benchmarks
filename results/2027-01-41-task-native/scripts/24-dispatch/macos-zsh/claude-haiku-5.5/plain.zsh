#!/bin/zsh
# Usage: /bin/zsh -f solution.zsh ROOT
# Validates ROOT/gate.jsonl (protocol v1 result gate) and ROOT/groups.json,
# then publishes ROOT/route.json with the two distinct enabled primary names.
# Nothing is written unless every input is valid.

export LC_ALL=C
set -o noclobber
setopt NO_NOMATCH

die() {
  print -u2 -- "solution.zsh: error: $*"
  exit 1
}

TMPOUT=""
cleanup() {
  if [[ -n $TMPOUT && -e $TMPOUT ]]; then
    rm -f -- "$TMPOUT"
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

# ---------- JSON parser (byte-oriented, UTF-8 validated separately) ----------
# Node tables: NT type (o a s n t f z), NV value, NC children.
# Objects list pair ids in NC; pairs keep decoded key in PK and value node in PV.
typeset -ga NT NV NC PK PV
typeset -gi NODES=0 PAIRS=0 POS=1 LEN=0 RV=0 GM=0 H4=0
typeset -g J="" SV="" GT=""

new_node() {
  (( NODES++ ))
  NT[NODES]=$1
  NV[NODES]=${2:-}
  NC[NODES]=""
  RV=$NODES
}

skip_ws() {
  local c
  while (( POS <= LEN )); do
    c=${J[POS]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') (( POS++ )) ;;
      *) break ;;
    esac
  done
}

# Appends the UTF-8 encoding of code point $1 to SV.
utf8_append() {
  local -i cp=$1 v
  local -a bs
  local hx b
  if (( cp < 0x80 )); then
    bs=($cp)
  elif (( cp < 0x800 )); then
    bs=($(( 0xC0 | (cp >> 6) )) $(( 0x80 | (cp & 0x3F) )))
  elif (( cp < 0x10000 )); then
    bs=($(( 0xE0 | (cp >> 12) )) $(( 0x80 | ((cp >> 6) & 0x3F) )) $(( 0x80 | (cp & 0x3F) )))
  else
    bs=($(( 0xF0 | (cp >> 18) )) $(( 0x80 | ((cp >> 12) & 0x3F) )) $(( 0x80 | ((cp >> 6) & 0x3F) )) $(( 0x80 | (cp & 0x3F) )))
  fi
  for v in $bs; do
    printf -v hx '%02x' $v
    printf -v b "\\x$hx"
    SV+=$b
  done
}

# Reads 4 hex digits at POS into H4.
read_hex4() {
  local h=${J[POS,POS+3]}
  [[ $h == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || die "bad unicode escape"
  (( H4 = 16#$h ))
  (( POS += 4 ))
}

# Parses the string starting at POS into SV (decoded).
parse_string() {
  local c e
  local -i cp lo
  SV=""
  (( POS++ ))
  while true; do
    (( POS <= LEN )) || die "unterminated string"
    c=${J[POS]}
    if [[ $c == '"' ]]; then
      (( POS++ ))
      return 0
    fi
    if [[ $c == '\' ]]; then
      (( POS++ ))
      (( POS <= LEN )) || die "bad escape"
      e=${J[POS]}
      (( POS++ ))
      case $e in
        '"') SV+='"' ;;
        '\') SV+='\' ;;
        /) SV+=/ ;;
        b) SV+=$'\b' ;;
        f) SV+=$'\f' ;;
        n) SV+=$'\n' ;;
        r) SV+=$'\r' ;;
        t) SV+=$'\t' ;;
        u)
          read_hex4
          cp=$H4
          if (( cp >= 0xD800 && cp <= 0xDBFF )); then
            [[ ${J[POS,POS+1]} == '\u' ]] || die "lone surrogate"
            (( POS += 2 ))
            read_hex4
            lo=$H4
            (( lo >= 0xDC00 && lo <= 0xDFFF )) || die "bad surrogate pair"
            cp=$(( 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00) ))
          elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
            die "lone surrogate"
          fi
          (( cp != 0 )) || die "NUL escape unsupported"
          utf8_append $cp
          ;;
        *) die "bad escape" ;;
      esac
    else
      if [[ $c == [[:cntrl:]] && $c != $'\x7f' ]]; then
        die "control character in string"
      fi
      SV+=$c
      (( POS++ ))
    fi
  done
}

parse_number() {
  local rest=${J[POS,LEN]}
  [[ $rest =~ '^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][-+]?[0-9]+)?' ]] || die "bad number"
  (( POS += ${#MATCH} ))
  new_node n
}

parse_literal() {
  local rest=${J[POS,LEN]}
  if [[ $rest == true* ]]; then
    (( POS += 4 )); new_node t
  elif [[ $rest == false* ]]; then
    (( POS += 5 )); new_node f
  elif [[ $rest == null* ]]; then
    (( POS += 4 )); new_node z
  else
    die "bad literal"
  fi
}

parse_array() {
  local -i id
  (( POS++ ))
  new_node a
  id=$RV
  skip_ws
  if (( POS <= LEN )) && [[ ${J[POS]} == ']' ]]; then
    (( POS++ ))
    RV=$id
    return 0
  fi
  while true; do
    skip_ws
    parse_value
    NC[id]+=" $RV"
    skip_ws
    (( POS <= LEN )) || die "unterminated array"
    case ${J[POS]} in
      ,) (( POS++ )) ;;
      ']') (( POS++ )); RV=$id; return 0 ;;
      *) die "bad array syntax" ;;
    esac
  done
}

parse_object() {
  local -i id pid
  local key v
  (( POS++ ))
  new_node o
  id=$RV
  skip_ws
  if (( POS <= LEN )) && [[ ${J[POS]} == '}' ]]; then
    (( POS++ ))
    RV=$id
    return 0
  fi
  while true; do
    skip_ws
    (( POS <= LEN )) && [[ ${J[POS]} == '"' ]] || die "expected object key"
    parse_string
    key=$SV
    skip_ws
    [[ ${J[POS]} == ':' ]] || die "expected colon"
    (( POS++ ))
    skip_ws
    parse_value
    v=$RV
    for pid in ${=NC[id]}; do
      [[ ${PK[pid]} == "$key" ]] && die "duplicate key"
    done
    (( PAIRS++ ))
    PK[PAIRS]=$key
    PV[PAIRS]=$v
    NC[id]+=" $PAIRS"
    skip_ws
    (( POS <= LEN )) || die "unterminated object"
    case ${J[POS]} in
      ,) (( POS++ )) ;;
      '}') (( POS++ )); RV=$id; return 0 ;;
      *) die "bad object syntax" ;;
    esac
  done
}

parse_value() {
  local c
  (( POS <= LEN )) || die "unexpected end of JSON"
  c=${J[POS]}
  case $c in
    '{') parse_object ;;
    '[') parse_array ;;
    '"') parse_string; new_node s "$SV" ;;
    t|f|n) parse_literal ;;
    -|[0-9]) parse_number ;;
    *) die "unexpected character in JSON" ;;
  esac
}

# Parses the whole text $1 as exactly one JSON value; sets RV.
parse_document() {
  J=$1
  LEN=${#J}
  POS=1
  skip_ws
  parse_value
  skip_ws
  (( POS > LEN )) || die "trailing data after JSON value"
}

# Looks up decoded key $2 in object node $1; sets GM. Returns 1 if absent.
get_member() {
  local pid
  for pid in ${=NC[$1]}; do
    if [[ ${PK[pid]} == "$2" ]]; then
      GM=${PV[pid]}
      return 0
    fi
  done
  return 1
}

# Reads regular file $1 into FILE_TEXT after checking encoding and NULs.
read_input() {
  local p=$1 content
  [[ -f $p && ! -L $p ]] || die "not a regular file: $p"
  iconv -f UTF-8 -t UTF-8 < "$p" > /dev/null 2>&1 || die "invalid UTF-8 in $p"
  tr -d '\000' < "$p" | cmp -s - "$p" || die "NUL byte in $p"
  content=$(cat "$p" && printf x) || die "cannot read $p"
  FILE_TEXT=${content%x}
}

# JSON-escapes string $1 into JS (including the surrounding quotes).
json_string() {
  local s=$1 c hx out=""
  local -i i
  for (( i = 1; i <= ${#s}; i++ )); do
    c=${s[i]}
    case $c in
      '"') out+='\"' ;;
      '\') out+='\\' ;;
      *)
        if [[ $c == [[:cntrl:]] && $c != $'\x7f' ]]; then
          printf -v hx '%04x' "'$c"
          out+="\\u$hx"
        else
          out+=$c
        fi
        ;;
    esac
  done
  JS="\"$out\""
}

# ---------- main ----------

(( $# == 1 )) || die "usage: solution.zsh ROOT"
ROOT=$1
R=$ROOT
[[ $R == /* ]] || R="./$R"
[[ -d $R && ! -L $R ]] || die "ROOT must be a real directory: $ROOT"

# Gate: optional log/progress records, then exactly one final result record.
read_input "$R/gate.jsonl"
GATE_TEXT=$FILE_TEXT
GATE_TEXT=${GATE_TEXT%$'\n'}
GATE_LINES=("${(@f)GATE_TEXT}")
[[ -n $FILE_TEXT ]] || die "gate.jsonl is empty"

gate_seen=0
for line in "${GATE_LINES[@]}"; do
  line=${line%$'\r'}
  (( gate_seen == 0 )) || die "record after final result"
  parse_document "$line"
  root=$RV
  [[ ${NT[$root]} == o ]] || die "gate record is not an object"
  typeset -a pl
  pl=(${=NC[$root]})
  (( ${#pl} == 2 )) || die "gate record must have exactly kind and payload"
  get_member $root kind || die "gate record lacks kind"
  kid=$GM
  [[ ${NT[$kid]} == s ]] || die "gate kind must be a string"
  case ${NV[$kid]} in
    log|progress)
      get_member $root "${NV[$kid]}" || die "missing payload for ${NV[$kid]}"
      ;;
    result)
      get_member $root result || die "missing result payload"
      payload=$GM
      [[ ${NT[$payload]} == o ]] || die "result payload must be an object"
      get_member $payload ready || die "result lacks ready"
      [[ ${NT[$GM]} == t ]] || die "result.ready must be true"
      gate_seen=1
      ;;
    *) die "unknown or forbidden gate kind: ${NV[$kid]}" ;;
  esac
done
(( gate_seen == 1 )) || die "no final result record in gate.jsonl"

# Groups: raw JSON array of groups, each with a members array.
read_input "$R/groups.json"
parse_document "$FILE_TEXT"
groups=$RV
[[ ${NT[$groups]} == a ]] || die "groups.json must be an array"

typeset -a NAMES
NAMES=()
for g in ${=NC[$groups]}; do
  [[ ${NT[$g]} == o ]] || die "group must be an object"
  get_member $g members || die "group lacks members"
  mem=$GM
  [[ ${NT[$mem]} == a ]] || die "members must be an array"
  for m in ${=NC[$mem]}; do
    [[ ${NT[$m]} == o ]] || die "member must be an object"
    get_member $m enabled || die "member lacks enabled"
    en=$GM
    [[ ${NT[$en]} == t || ${NT[$en]} == f ]] || die "enabled must be boolean"
    if [[ ${NT[$en]} == t ]]; then
      get_member $m primary || die "enabled member lacks primary"
      pr=$GM
      [[ ${NT[$pr]} == t || ${NT[$pr]} == f ]] || die "primary must be boolean"
      get_member $m name || die "enabled member lacks name"
      nm=$GM
      [[ ${NT[$nm]} == s ]] || die "name must be a string"
      [[ -n ${NV[$nm]} ]] || die "name must be nonempty"
      if [[ ${NT[$pr]} == t ]]; then
        NAMES+=("${NV[$nm]}")
      fi
    fi
  done
done

typeset -a UNIQ
UNIQ=("${(@u)NAMES}")
(( ${#UNIQ} == 2 )) || die "expected exactly two distinct primary names, got ${#UNIQ}"
if [[ ${UNIQ[1]} > ${UNIQ[2]} ]]; then
  UNIQ=("${UNIQ[2]}" "${UNIQ[1]}")
fi
json_string "${UNIQ[1]}"; first=$JS
json_string "${UNIQ[2]}"; second=$JS
OUT_TEXT="[$first,$second]"

# Publish atomically: write a temp file in ROOT, then rename over route.json.
OUT_FILE="$R/route.json"
if [[ -L $OUT_FILE ]] || [[ -e $OUT_FILE && ! -f $OUT_FILE ]]; then
  die "route.json exists and is not a regular file"
fi
TMPOUT="$R/.route.json.tmp.$$"
: > "$TMPOUT" || die "cannot create temporary file"
print -r -- "$OUT_TEXT" >| "$TMPOUT" || die "cannot write temporary file"
mv -f "$TMPOUT" "$OUT_FILE" || die "cannot publish route.json"
TMPOUT=""
exit 0
