#!/bin/zsh -f
# solution.zsh ROOT
# Reads ROOT/feed.jsonl (protocol-v1 JSON Lines), validates it completely,
# and atomically writes ROOT/names.json: a sorted JSON array of the distinct
# active row names. Pure zsh; byte-oriented (LC_ALL=C) so UTF-8 bytes are
# kept intact and byte order equals Unicode scalar order.

emulate -L zsh
export LC_ALL=C

typeset -g TMP_OUT=""

cleanup() {
  if [[ -n $TMP_OUT && -e $TMP_OUT ]]; then
    rm -f -- "$TMP_OUT"
  fi
  return 0
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

die() {
  print -u2 -- "solution.zsh: error: $*"
  exit 1
}

# ---------------------------------------------------------------- JSON parser
# Nodes: T[id] type (o object, a array, s string, n number, t true, f false,
# z null); V[id] decoded string value; K[id] decoded key (for object members);
# CH[id] space-separated child ids.
typeset -gA T V K CH
typeset -g NID=0
typeset -gA PA
typeset -g PN=0 PP=1
typeset -g RV="" RS="" RS8="" RN=""

_mk() {
  (( NID += 1 ))
  T[$NID]=$1
  V[$NID]=$2
  RV=$NID
}

_ws() {
  local c
  while (( PP <= PN )); do
    c=${PA[$PP]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') (( PP += 1 )) ;;
      *) break ;;
    esac
  done
}

# _hex4 START: decode exactly four hex digits at PS[START..] into RN
_hex4() {
  local s="${PA[$1]}${PA[$(($1+1))]}${PA[$(($1+2))]}${PA[$(($1+3))]}"
  [[ $s == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
  RN=$(( 0x$s ))
  return 0
}

# _utf8 CODEPOINT: encode as UTF-8 bytes into RS8
_utf8() {
  local c=$1 f
  if (( c < 0x80 )); then
    printf -v f '\\x%02x' $c
  elif (( c < 0x800 )); then
    printf -v f '\\x%02x\\x%02x' $(( 0xC0 | (c >> 6) )) $(( 0x80 | (c & 0x3F) ))
  elif (( c < 0x10000 )); then
    printf -v f '\\x%02x\\x%02x\\x%02x' $(( 0xE0 | (c >> 12) )) \
      $(( 0x80 | ((c >> 6) & 0x3F) )) $(( 0x80 | (c & 0x3F) ))
  else
    printf -v f '\\x%02x\\x%02x\\x%02x\\x%02x' $(( 0xF0 | (c >> 18) )) \
      $(( 0x80 | ((c >> 12) & 0x3F) )) $(( 0x80 | ((c >> 6) & 0x3F) )) \
      $(( 0x80 | (c & 0x3F) ))
  fi
  printf -v RS8 -- "$f"
  return 0
}

# _string: PS[PP] is the opening quote; decoded result in RS
_string() {
  local out="" c e code lo adv
  (( PP += 1 ))
  while true; do
    (( PP <= PN )) || return 1
    c=${PA[$PP]}
    if [[ $c == '"' ]]; then
      (( PP += 1 ))
      RS=$out
      return 0
    elif [[ $c == '\' ]]; then
      e=${PA[$((PP+1))]}
      adv=2
      case $e in
        '"'|'\'|/) out+=$e ;;
        b) out+=$'\b' ;;
        f) out+=$'\f' ;;
        n) out+=$'\n' ;;
        r) out+=$'\r' ;;
        t) out+=$'\t' ;;
        u)
          _hex4 $(( PP + 2 )) || return 1
          code=$RN
          adv=6
          if (( code >= 0xD800 && code <= 0xDBFF )); then
            [[ ${PA[$((PP+6))]} == '\' && ${PA[$((PP+7))]} == u ]] || return 1
            _hex4 $(( PP + 8 )) || return 1
            lo=$RN
            (( lo >= 0xDC00 && lo <= 0xDFFF )) || return 1
            code=$(( 0x10000 + ((code - 0xD800) << 10) + (lo - 0xDC00) ))
            adv=12
          elif (( (code >= 0xDC00 && code <= 0xDFFF) || code == 0 )); then
            return 1
          fi
          _utf8 $code || return 1
          out+=$RS8
          ;;
        *) return 1 ;;
      esac
      (( PP += adv ))
    else
      if [[ $c == [[:cntrl:]] && $c != $'\x7f' ]]; then
        return 1
      fi
      out+=$c
      (( PP += 1 ))
    fi
  done
}

# _digits: consume one or more ASCII digits at PP
_digits() {
  local n=0
  while [[ ${PA[$PP]} == [0-9] ]]; do
    (( PP += 1 ))
    (( n += 1 ))
  done
  (( n > 0 ))
}

# _number: -?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?
_number() {
  if [[ ${PA[$PP]} == '-' ]]; then
    (( PP += 1 ))
  fi
  if [[ ${PA[$PP]} == 0 ]]; then
    (( PP += 1 ))
  elif [[ ${PA[$PP]} == [1-9] ]]; then
    _digits || return 1
  else
    return 1
  fi
  if [[ ${PA[$PP]} == '.' ]]; then
    (( PP += 1 ))
    _digits || return 1
  fi
  if [[ ${PA[$PP]} == [eE] ]]; then
    (( PP += 1 ))
    if [[ ${PA[$PP]} == [+-] ]]; then
      (( PP += 1 ))
    fi
    _digits || return 1
  fi
  _mk n ""
  return 0
}

_lit() {
  local w=$1 t=$2 i s=""
  for (( i = PP; i < PP + ${#w}; i++ )); do
    s+=${PA[$i]}
  done
  [[ $s == "$w" ]] || return 1
  (( PP += ${#w} ))
  _mk $t ""
  return 0
}

_object() {
  local kids="" key child
  local -A seen
  (( PP += 1 ))
  _ws
  if (( PP <= PN )) && [[ ${PA[$PP]} == '}' ]]; then
    (( PP += 1 ))
    _mk o ""
    return 0
  fi
  while true; do
    _ws
    (( PP <= PN )) && [[ ${PA[$PP]} == '"' ]] || return 1
    _string || return 1
    key=$RS
    [[ -z ${seen[k$key]} ]] || return 1
    seen[k$key]=1
    _ws
    (( PP <= PN )) && [[ ${PA[$PP]} == ':' ]] || return 1
    (( PP += 1 ))
    _value || return 1
    child=$RV
    K[$child]=$key
    kids+=" $child"
    _ws
    (( PP <= PN )) || return 1
    case ${PA[$PP]} in
      ',') (( PP += 1 )) ;;
      '}') (( PP += 1 )); break ;;
      *) return 1 ;;
    esac
  done
  _mk o ""
  CH[$RV]=$kids
  return 0
}

_array() {
  local kids=""
  (( PP += 1 ))
  _ws
  if (( PP <= PN )) && [[ ${PA[$PP]} == ']' ]]; then
    (( PP += 1 ))
    _mk a ""
    return 0
  fi
  while true; do
    _value || return 1
    kids+=" $RV"
    _ws
    (( PP <= PN )) || return 1
    case ${PA[$PP]} in
      ',') (( PP += 1 )) ;;
      ']') (( PP += 1 )); break ;;
      *) return 1 ;;
    esac
  done
  _mk a ""
  CH[$RV]=$kids
  return 0
}

_value() {
  _ws
  (( PP <= PN )) || return 1
  case ${PA[$PP]} in
    '{') _object ;;
    '[') _array ;;
    '"') _string || return 1; _mk s "$RS" ;;
    '-'|[0-9]) _number ;;
    't') _lit true t ;;
    'f') _lit false f ;;
    'n') _lit null z ;;
    *) return 1 ;;
  esac
}

# parse_json TEXT: full-document parse; root node in RV
parse_json() {
  PA=(); local ch i=0; for ch in "${(@s::)1}"; do i=$(( i + 1 )); PA[$i]=$ch; done
  PN=${#PA}
  PP=1
  T=(); V=(); K=(); CH=()
  NID=0
  _value || return 1
  _ws
  (( PP > PN )) || return 1
  return 0
}

# _get OBJ KEY: member node whose decoded key is KEY, into RV; status 1 if none
_get() {
  local k
  RV=""
  for k in ${=CH[$1]}; do
    if [[ ${K[$k]} == "$2" ]]; then
      RV=$k
      return 0
    fi
  done
  return 1
}

# _jstr STRING: JSON string literal (with quotes) into RS
_jstr() {
  local s=$1 c o i out='"'
  for (( i = 1; i <= ${#s}; i++ )); do
    c=${s[i]}
    case $c in
      '"') out+='\"' ;;
      '\') out+='\\' ;;
      $'\b') out+='\b' ;;
      $'\f') out+='\f' ;;
      $'\n') out+='\n' ;;
      $'\r') out+='\r' ;;
      $'\t') out+='\t' ;;
      *)
        if [[ $c == [[:cntrl:]] && $c != $'\x7f' ]]; then
          printf -v o '%04x' "'$c"
          out+="\\u$o"
        else
          out+=$c
        fi
        ;;
    esac
  done
  RS="$out\""
  return 0
}

# ------------------------------------------------------------------ arguments
if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi
ROOT=$1

case $ROOT in -*) ROOT=./$ROOT ;; esac
[[ -d $ROOT && ! -L $ROOT ]] || die "ROOT is not a directory: $ROOT"
FEED=$ROOT/feed.jsonl
OUT=$ROOT/names.json

[[ -f $FEED && ! -L $FEED ]] || die "feed.jsonl is missing or not a regular file"
if [[ -n $(find -- "$FEED" -maxdepth 0 -links +1 -print) ]]; then
  die "feed.jsonl has extra hard links"
fi
if [[ -e $OUT || -L $OUT ]]; then
  [[ -f $OUT && ! -L $OUT ]] || die "names.json exists and is not a regular file"
fi

# ------------------------------------------------------------ input validation
size=$(wc -c < "$FEED") || die "cannot stat feed.jsonl"
nonnul=$(tr -d '\000' < "$FEED" | wc -c) || die "cannot read feed.jsonl"
(( size == nonnul )) || die "feed.jsonl contains NUL bytes"
iconv -f UTF-8 -t UTF-8 < "$FEED" > /dev/null 2>&1 || die "feed.jsonl is not valid UTF-8"

raw=$(cat -- "$FEED" && print -rn -- x) || die "cannot read feed.jsonl"
[[ $raw == *x ]] || die "cannot read feed.jsonl"
content=${raw%x}
[[ -n $content ]] || die "feed.jsonl is empty"

# Split into lines without losing empty lines: append a sentinel first.
sentinel="Z"
withsent="$content$sentinel"
lines=("${(@f)withsent}")
if [[ $content == *$'\n' ]]; then
  lines[-1]=()
else
  lines[-1]=${lines[-1]%$sentinel}
fi
nlines=${#lines}
(( nlines > 0 )) || die "feed.jsonl has no lines"

ACTIVE=()
nresults=0
result_line=0
lineno=0
for line in "${lines[@]}"; do
  lineno=$(( lineno + 1 ))
  line=${line%$'\r'}
  parse_json "$line" || die "line $lineno: malformed JSON"
  root=$RV
  [[ ${T[$root]} == o ]] || die "line $lineno: not an object"
  _get "$root" kind || die "line $lineno: missing kind"
  kn=$RV
  [[ ${T[$kn]} == s ]] || die "line $lineno: kind is not a string"
  kind=${V[$kn]}
  case $kind in
    log|progress)
      _get "$root" "$kind" || die "line $lineno: missing $kind payload"
      [[ ${T[$RV]} == o ]] || die "line $lineno: $kind payload is not an object"
      ;;
    error)
      die "line $lineno: error record present"
      ;;
    result)
      _get "$root" result || die "line $lineno: missing result payload"
      [[ ${T[$RV]} == o ]] || die "line $lineno: result payload is not an object"
      nresults=$(( nresults + 1 ))
      result_line=$lineno
      ;;
    data)
      _get "$root" data || die "line $lineno: missing data payload"
      payload=$RV
      [[ ${T[$payload]} == o ]] || die "line $lineno: data payload is not an object"
      _get "$payload" rows || die "line $lineno: missing data.rows"
      rows=$RV
      [[ ${T[$rows]} == a ]] || die "line $lineno: data.rows is not an array"
      for r in ${=CH[$rows]}; do
        [[ ${T[$r]} == o ]] || die "line $lineno: row is not an object"
        _get "$r" active || die "line $lineno: row missing active"
        av=$RV
        [[ ${T[$av]} == t || ${T[$av]} == f ]] || die "line $lineno: active is not boolean"
        _get "$r" name || die "line $lineno: row missing name"
        nv=$RV
        [[ ${T[$nv]} == s ]] || die "line $lineno: name is not a string"
        [[ -n ${V[$nv]} ]] || die "line $lineno: name is empty"
        if [[ ${T[$av]} == t ]]; then
          ACTIVE+=("${V[$nv]}")
        fi
      done
      ;;
    *)
      die "line $lineno: unknown kind"
      ;;
  esac
done

(( nresults == 1 )) || die "expected exactly one result record, found $nresults"
(( result_line == nlines )) || die "result is not the final record"

# --------------------------------------------------------------- build output
SORTED=("${(@ou)ACTIVE}")
json="["
sep=""
for n in "${SORTED[@]}"; do
  _jstr "$n"
  json+="$sep$RS"
  sep=","
done
json+="]"

# ----------------------------------------------------------- atomic write
TMP_OUT=$(mktemp "$ROOT/.names.json.XXXXXX") || die "cannot create temporary file"
print -rn -- "$json"$'\n' > "$TMP_OUT" || die "cannot write temporary file"
chmod 644 "$TMP_OUT" || die "cannot set permissions"
mv -f "$TMP_OUT" "$OUT" || die "cannot replace names.json"
TMP_OUT=""
exit 0
