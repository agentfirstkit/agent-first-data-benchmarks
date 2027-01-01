#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Updates ROOT/queue.json "state" from ROOT/loads.json left/right/limit.
LC_ALL=C
export LC_ALL

die() { print -r -- "solution.zsh: error: $*" >&2; exit 1 }

# Read a whole file byte-exactly (keeps trailing newlines). Sets FILE_CONTENT.
read_file() {
  local out
  out=$(cat -- "$1" && print -n x) || die "cannot read $1"
  FILE_CONTENT=${out%x}
}

# Reject files containing NUL bytes (zsh strings cannot hold them).
nul_check() {
  tr -d '\000' < "$1" | cmp -s - "$1" || die "NUL byte or read error in $1"
}

ord() { printf -v ORD '%d' "'$1" }

skip_ws() {
  local c
  while (( JP < JN )); do
    c=${JS[JP+1]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') (( JP += 1 )) ;;
      *) break ;;
    esac
  done
}

# At opening quote. Sets SD (decoded ASCII-ish text), SBAD (1 if non-printable or non-ASCII).
parse_string() {
  local c h code ch oct
  SD=""; SBAD=0
  (( JP += 1 ))
  while true; do
    (( JP < JN )) || die "unterminated string"
    c=${JS[JP+1]}
    [[ $c == '"' ]] && break
    if [[ $c == '\' ]]; then
      (( JP += 1 ))
      (( JP < JN )) || die "bad escape"
      c=${JS[JP+1]}
      case $c in
        '"') SD+='"' ;;
        '\') SD+='\' ;;
        /) SD+='/' ;;
        b|f|n|r|t) SD+='?'; SBAD=1 ;;
        u)
          (( JP + 4 < JN )) || die "bad unicode escape"
          h=${JS[JP+2,JP+5]}
          [[ $h == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || die "bad unicode escape"
          code=$(( 16#$h ))
          if (( code >= 32 && code <= 126 )); then
            printf -v oct '%03o' $code
            printf -v ch "\\$oct"
            SD+=$ch
          else
            SD+='?'; SBAD=1
          fi
          (( JP += 4 ))
          ;;
        *) die "bad escape" ;;
      esac
    else
      ord "$c"
      (( ORD >= 0 && ORD < 32 )) && die "control character in string"
      if (( ORD >= 128 || ORD < 0 )); then
        SD+='?'; SBAD=1
      else
        SD+=$c
      fi
    fi
    (( JP += 1 ))
  done
  (( JP += 1 ))
}

parse_number() {
  local sub=${JS:$JP} re='^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?'
  [[ $sub =~ $re ]] || die "bad number"
  SNUM=$MATCH
  (( JP += ${#MATCH} ))
}

parse_lit() {
  local w=$1 n=${#1}
  [[ ${JS[JP+1,JP+n]} == $w ]] || die "bad literal"
  (( JP += n ))
}

parse_value() {
  local level=$1 c start=$JP
  (( JP < JN )) || die "unexpected end of input"
  c=${JS[JP+1]}
  case $c in
    '{') parse_object $level; VT=object ;;
    '[') parse_array $level; VT=array ;;
    '"') parse_string; VT=string; VD=$SD; VBAD=$SBAD ;;
    '-'|[0-9]) parse_number; VT=number; VD=$SNUM ;;
    t) parse_lit true; VT=true ;;
    f) parse_lit false; VT=false ;;
    n) parse_lit null; VT=null ;;
    *) die "unexpected character" ;;
  esac
  VB=$start
  VE=$JP
}

parse_object() {
  local level=$1 c kd kbad vb ve vt vd
  (( JP += 1 ))
  skip_ws
  c=${JS[JP+1]}
  if [[ $c == '}' ]]; then (( JP += 1 )); return 0; fi
  while true; do
    skip_ws
    c=${JS[JP+1]}
    [[ $c == '"' ]] || die "expected object key"
    parse_string
    kd=$SD; kbad=$SBAD
    skip_ws
    [[ ${JS[JP+1]} == ':' ]] || die "expected colon"
    (( JP += 1 ))
    skip_ws
    parse_value $(( level + 1 ))
    if (( level == 0 )); then
      MK+=("$kd"); MKB+=($kbad)
      MT+=("$VT"); MB+=($VB); ME+=($VE); MD+=("$VD")
    fi
    skip_ws
    c=${JS[JP+1]}
    if [[ $c == ',' ]]; then
      (( JP += 1 ))
    elif [[ $c == '}' ]]; then
      (( JP += 1 )); break
    else
      die "expected , or }"
    fi
  done
}

parse_array() {
  local level=$1 c
  (( JP += 1 ))
  skip_ws
  c=${JS[JP+1]}
  if [[ $c == ']' ]]; then (( JP += 1 )); return 0; fi
  while true; do
    skip_ws
    parse_value $(( level + 1 ))
    skip_ws
    c=${JS[JP+1]}
    if [[ $c == ',' ]]; then
      (( JP += 1 ))
    elif [[ $c == ']' ]]; then
      (( JP += 1 )); break
    else
      die "expected , or ]"
    fi
  done
}

# Parse a complete JSON document held in $1; top level must be an object.
parse_doc() {
  JS=$1; JN=${#JS}; JP=0
  MK=(); MKB=(); MT=(); MB=(); ME=(); MD=()
  skip_ws
  parse_value 0
  skip_ws
  (( JP == JN )) || die "trailing data after JSON value"
  [[ $VT == object ]] || die "top-level value must be an object"
}

# Die on duplicate keys or non-ASCII / non-printable decoded keys.
check_keys() {
  local i j
  for (( i=1; i<=${#MK[@]}; i++ )); do
    (( MKB[i] == 0 )) || die "invalid key name"
    for (( j=1; j<i; j++ )); do
      [[ "${MK[i]}" == "${MK[j]}" ]] && die "duplicate key"
    done
  done
}

# Sets FIDX to the index of the unique top-level member named $1.
find_key() {
  local i found=0
  FIDX=0
  for (( i=1; i<=${#MK[@]}; i++ )); do
    if [[ "${MK[i]}" == "$1" ]]; then
      (( found += 1 )); FIDX=$i
    fi
  done
  (( found == 1 )) || die "member $1 missing or duplicated"
}

# Sets GOT to integer value of top-level member $1 (must be 0..9999 integer).
get_int() {
  find_key "$1"
  [[ ${MT[FIDX]} == number ]] || die "$1 is not a JSON integer"
  local txt=${MD[FIDX]}
  [[ $txt =~ '^(0|[1-9][0-9]{0,3})$' ]] || die "$1 is not an integer in 0..9999"
  GOT=$(( txt ))
}

# ---- main ----
[[ $# -ge 1 ]] || die "usage: solution.zsh ROOT"
root=$1
case $root in -*) root=./$root ;; esac
[[ -d $root ]] || die "ROOT is not a directory"
qf=$root/queue.json
lf=$root/loads.json
[[ -f $qf && ! -L $qf ]] || die "queue.json missing or not a regular file"
[[ -f $lf && ! -L $lf ]] || die "loads.json missing or not a regular file"

nul_check "$qf"
read_file "$qf"; qs=$FILE_CONTENT
parse_doc "$qs"
check_keys
find_key state
[[ ${MT[FIDX]} == string ]] || die "state is not a string"
qstate=${MD[FIDX]}
QB=${MB[FIDX]}
QE=${ME[FIDX]}

if [[ $qstate == closed ]]; then
  exit 0
fi
[[ $qstate == open || $qstate == full ]] || die "state must be open or full"

nul_check "$lf"
read_file "$lf"; ls_content=$FILE_CONTENT
parse_doc "$ls_content"
check_keys
get_int left;  L=$GOT
get_int right; R=$GOT
get_int limit; LIM=$GOT

if (( L + R >= LIM )); then
  newstate=full
else
  newstate=open
fi

if [[ $newstate == $qstate ]]; then
  exit 0
fi

# Re-check that queue.json has not changed since it was validated.
read_file "$qf"
[[ $FILE_CONTENT == "$qs" ]] || die "queue.json changed during update"

newdoc=${qs:0:$QB}'"'$newstate'"'${qs:$QE}
printf '%s' "$newdoc" > "$qf" || die "write failed for queue.json"
exit 0
