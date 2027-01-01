#!/bin/zsh
# Usage: /bin/zsh -f solution.zsh ROOT
# Updates ROOT/ticket.json in place. Validates everything before writing.
# Exit 0 on success; nonzero (with the file unchanged) on any invalid input.

setopt noglob
export LC_ALL=C

typeset -g ROOT="" TICKET="" LOCK="" RAW="" OUT=""
typeset -g LOCKED=0 I=1 N=0 STS=0 STE=0 VS=0 VE=0 VT="" AC=0 DEC=""
typeset -g LEAD="" TAIL=""
typeset -ga C TK TKS TKE TVS TVE TVT TAC
typeset -gA ORD

cleanup() {
  if (( LOCKED )); then
    rm -f -- "$LOCK"
    LOCKED=0
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

die() {
  print -u2 -r -- "solution.zsh: error: $*"
  exit 1
}

# ---- byte helpers -------------------------------------------------------

build_ord() {
  local b h p
  for (( b = 0; b < 256; b++ )); do
    printf -v h '%02x' $b
    printf -v p "\\x$h"
    ORD[$p]=$b
  done
}

# Byte-level UTF-8 validation (strict: no overlongs, no surrogates, max U+10FFFF)
# and rejection of control bytes other than TAB, LF, CR.
validate_bytes() {
  local i=1 b k c2 need lo hi
  while (( i <= N )); do
    b=${ORD[${C[i]}]}
    if (( b < 0x80 )); then
      if (( b < 0x20 && b != 9 && b != 10 && b != 13 )); then
        return 1
      fi
      (( i += 1 ))
      continue
    fi
    if (( b >= 0xC2 && b <= 0xDF )); then need=1; lo=128; hi=191
    elif (( b == 0xE0 )); then need=2; lo=160; hi=191
    elif (( (b >= 0xE1 && b <= 0xEC) || b == 0xEE || b == 0xEF )); then need=2; lo=128; hi=191
    elif (( b == 0xED )); then need=2; lo=128; hi=159
    elif (( b == 0xF0 )); then need=3; lo=144; hi=191
    elif (( b >= 0xF1 && b <= 0xF3 )); then need=3; lo=128; hi=191
    elif (( b == 0xF4 )); then need=3; lo=128; hi=143
    else
      return 1
    fi
    (( i + need <= N )) || return 1
    for (( k = 1; k <= need; k++ )); do
      c2=${ORD[${C[i+k]}]}
      if (( k == 1 )); then
        (( c2 >= lo && c2 <= hi )) || return 1
      else
        (( c2 >= 128 && c2 <= 191 )) || return 1
      fi
    done
    (( i += need + 1 ))
  done
  return 0
}

# Encode code point $1 as UTF-8, appending the bytes to global ENC_OUT
encode_cp() {
  local cp=$1 b h p
  local -a bl
  if (( cp < 0x80 )); then
    bl=($cp)
  elif (( cp < 0x800 )); then
    bl=($(( 0xC0 | (cp >> 6) )) $(( 0x80 | (cp & 0x3F) )))
  elif (( cp < 0x10000 )); then
    bl=($(( 0xE0 | (cp >> 12) )) $(( 0x80 | ((cp >> 6) & 0x3F) )) $(( 0x80 | (cp & 0x3F) )))
  else
    bl=($(( 0xF0 | (cp >> 18) )) $(( 0x80 | ((cp >> 12) & 0x3F) )) $(( 0x80 | ((cp >> 6) & 0x3F) )) $(( 0x80 | (cp & 0x3F) )))
  fi
  for b in $bl; do
    printf -v h '%02x' $b
    printf -v p "\\x$h"
    ENC_OUT+=$p
  done
}

# ---- JSON scanning (positions are 1-based indices into C) ---------------

perr() {
  die "invalid JSON: $1 (near byte $I)"
}

skip_ws() {
  local ch
  while (( I <= N )); do
    ch=${C[I]}
    case $ch in
      ' '|$'\t'|$'\n'|$'\r') (( I += 1 )) ;;
      *) break ;;
    esac
  done
}

hex4_at() {
  local p=$1 k
  (( p + 3 <= N )) || return 1
  for (( k = 0; k < 4; k++ )); do
    case ${C[p+k]} in
      [0-9a-fA-F]) ;;
      *) return 1 ;;
    esac
  done
  return 0
}

hex4_val() {
  local p=$1
  printf -v HEXV '%s' "${(j::)C[p,p+3]}"
  HEXV=$(( 16#$HEXV ))
}

# Scan a string starting at I (must be '"'). Sets STS, STE (quote indices).
parse_string() {
  local st=$I ch
  STS=$st
  (( I += 1 ))
  while true; do
    (( I <= N )) || perr "unterminated string"
    ch=${C[I]}
    case $ch in
      '"')
        STE=$I
        (( I += 1 ))
        return 0 ;;
      \\)
        (( I + 1 <= N )) || perr "unterminated escape"
        case ${C[I+1]} in
          '"'|\\|/|b|f|n|r|t) (( I += 2 )) ;;
          u)
            hex4_at $((I + 2)) || perr "bad unicode escape"
            hex4_val $((I + 2))
            if (( HEXV >= 0xDC00 && HEXV <= 0xDFFF )); then
              perr "lone low surrogate"
            elif (( HEXV >= 0xD800 && HEXV <= 0xDBFF )); then
              (( I + 7 <= N )) && [[ ${C[I+6]} == "\\" && ${C[I+7]} == u ]] || perr "lone high surrogate"
              hex4_at $((I + 8)) || perr "bad unicode escape"
              hex4_val $((I + 8))
              (( HEXV >= 0xDC00 && HEXV <= 0xDFFF )) || perr "lone high surrogate"
              (( I += 6 ))
            fi
            (( I += 6 ))
            ;;
          *) perr "bad escape" ;;
        esac
        ;;
      $'\t'|$'\n'|$'\r') perr "control character in string" ;;
      *) (( I += 1 )) ;;
    esac
  done
}

# Decode the content C[a..b] (inclusive) of a validated string into DEC.
decode() {
  local j=$1 e=$2 ch cp lo
  local out=""
  ENC_OUT=""
  while (( j <= e )); do
    ch=${C[j]}
    if [[ $ch != "\\" ]]; then
      out+=$ch
      (( j += 1 ))
      continue
    fi
    ch=${C[j+1]}
    case $ch in
      '"') out+='"'; (( j += 2 )) ;;
      \\) out+='\'; (( j += 2 )) ;;
      /) out+='/'; (( j += 2 )) ;;
      b) out+=$'\b'; (( j += 2 )) ;;
      f) out+=$'\f'; (( j += 2 )) ;;
      n) out+=$'\n'; (( j += 2 )) ;;
      r) out+=$'\r'; (( j += 2 )) ;;
      t) out+=$'\t'; (( j += 2 )) ;;
      u)
        hex4_val $((j + 2))
        cp=$HEXV
        (( j += 6 ))
        if (( cp >= 0xD800 && cp <= 0xDBFF )); then
          [[ ${C[j]} == "\\" && ${C[j+1]} == u ]] || die "lone surrogate in string"
          hex4_at $((j + 2)) || die "bad unicode escape"
          hex4_val $((j + 2))
          lo=$HEXV
          (( lo >= 0xDC00 && lo <= 0xDFFF )) || die "lone surrogate in string"
          cp=$(( 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00) ))
          (( j += 6 ))
        elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
          die "lone surrogate in string"
        fi
        (( cp != 0 )) || die "NUL code point (\\u0000) is not supported"
        encode_cp $cp
        out+=$ENC_OUT
        ENC_OUT=""
        ;;
      *) die "internal: bad escape during decode" ;;
    esac
  done
  DEC=$out
}

lit() {
  local w=$1 L=${#1}
  (( I + L - 1 <= N )) || perr "bad literal"
  [[ "${(j::)C[I,I+L-1]}" == "$w" ]] || perr "bad literal"
  (( I += L ))
}

digits() {
  while (( I <= N )) && [[ ${C[I]} == [0-9] ]]; do
    (( I += 1 ))
  done
}

need_digit() {
  (( I <= N )) && [[ ${C[I]} == [0-9] ]] || perr "digit expected"
}

parse_number() {
  if [[ ${C[I]} == '-' ]]; then
    (( I += 1 ))
  fi
  (( I <= N )) || perr "bad number"
  case ${C[I]} in
    0) (( I += 1 )) ;;
    [1-9]) (( I += 1 )); digits ;;
    *) perr "bad number" ;;
  esac
  if (( I <= N )) && [[ ${C[I]} == '.' ]]; then
    (( I += 1 ))
    need_digit
    digits
  fi
  if (( I <= N )) && [[ ${C[I]} == [eE] ]]; then
    (( I += 1 ))
    if (( I <= N )) && [[ ${C[I]} == [+-] ]]; then
      (( I += 1 ))
    fi
    need_digit
    digits
  fi
}

# parse_value: sets VS, VE (inclusive), VT, AC (array element count)
parse_value() {
  local st
  skip_ws
  (( I <= N )) || perr "unexpected end of input"
  st=$I
  case ${C[I]} in
    '"') parse_string; VT=s ;;
    '{') parse_object 0; VT=o ;;
    '[') parse_array; VT=a ;;
    t) lit true; VT=t ;;
    f) lit false; VT=f ;;
    n) lit null; VT=n ;;
    -|[0-9]) parse_number; VT=d ;;
    *) perr "unexpected character" ;;
  esac
  VS=$st
  VE=$(( I - 1 ))
}

# parse_object $1 : 1 for the top-level object (records members into TK... arrays)
parse_object() {
  local top=$1 kst ked key vs ve vt ac
  local -A seen
  (( I += 1 ))
  skip_ws
  (( I <= N )) || perr "unterminated object"
  if [[ ${C[I]} == '}' ]]; then
    (( I += 1 ))
    return 0
  fi
  while true; do
    skip_ws
    (( I <= N )) || perr "unterminated object"
    [[ ${C[I]} == '"' ]] || perr "object key expected"
    parse_string
    kst=$STS
    ked=$STE
    decode $(( kst + 1 )) $(( ked - 1 ))
    key=$DEC
    if (( ${+seen[$key]} )); then
      die "duplicate key in object"
    fi
    seen[$key]=1
    skip_ws
    (( I <= N )) && [[ ${C[I]} == ':' ]] || perr "colon expected"
    (( I += 1 ))
    parse_value
    vs=$VS
    ve=$VE
    vt=$VT
    ac=$AC
    if (( top )); then
      TK+=("$key")
      TKS+=($kst)
      TKE+=($ked)
      TVS+=($vs)
      TVE+=($ve)
      TVT+=("$vt")
      TAC+=($ac)
    fi
    skip_ws
    (( I <= N )) || perr "unterminated object"
    case ${C[I]} in
      ',') (( I += 1 )) ;;
      '}') (( I += 1 )); return 0 ;;
      *) perr "',' or '}' expected" ;;
    esac
  done
}

parse_array() {
  local cnt=0
  (( I += 1 ))
  skip_ws
  (( I <= N )) || perr "unterminated array"
  if [[ ${C[I]} == ']' ]]; then
    (( I += 1 ))
    AC=0
    return 0
  fi
  while true; do
    parse_value
    cnt=$(( cnt + 1 ))
    skip_ws
    (( I <= N )) || perr "unterminated array"
    case ${C[I]} in
      ',') (( I += 1 )) ;;
      ']') (( I += 1 )); AC=$cnt; return 0 ;;
      *) perr "',' or ']' expected" ;;
    esac
  done
}

# ---- main ---------------------------------------------------------------

main() {
  local k ia=0 is=0 ih=0 id=0 first=1 lsout links fresh lead tail

  (( $# == 1 )) || die "usage: solution.zsh ROOT"
  ROOT=$1
  [[ -n $ROOT ]] || die "ROOT is empty"
  [[ ! -L $ROOT ]] || die "ROOT is a link"
  [[ -d $ROOT ]] || die "ROOT is not a directory"
  TICKET=$ROOT/ticket.json
  LOCK=$ROOT/ticket.json.lock
  [[ ! -L $TICKET ]] || die "ticket.json is a link"
  [[ -f $TICKET ]] || die "ticket.json is not a regular file"
  [[ -r $TICKET && -w $TICKET ]] || die "ticket.json is not readable and writable"

  lsout=$(ls -l -- "$TICKET") || die "cannot stat ticket.json"
  links=$(print -r -- "$lsout" | awk '{print $2}') || die "cannot stat ticket.json"
  [[ $links == 1 ]] || die "ticket.json has multiple links"

  # NUL bytes cannot be represented in zsh strings; reject them up front.
  LC_ALL=C tr -d '\000' < "$TICKET" | cmp -s -- - "$TICKET" || die "ticket.json contains NUL bytes"

  RAW=$(cat -- "$TICKET"; print -rn -- .) || die "cannot read ticket.json"
  RAW=${RAW%.}

  build_ord
  C=("${(@s::)RAW}")
  N=${#C}
  (( N > 0 )) || die "ticket.json is empty"
  validate_bytes || die "ticket.json is not valid UTF-8 or contains control characters"

  I=1
  TK=(); TKS=(); TKE=(); TVS=(); TVE=(); TVT=(); TAC=()
  skip_ws
  (( I <= N )) && [[ ${C[I]} == '{' ]] || die "top-level value must be an object"
  LEAD=${(j::)C[1,I-1]}
  parse_object 1
  local p0=$I
  skip_ws
  (( I > N )) || perr "trailing data after top-level value"
  TAIL=${(j::)C[p0,N]}

  for (( k = 1; k <= ${#TK}; k++ )); do
    case ${TK[k]} in
      approved) ia=$k ;;
      state) is=$k ;;
      history) ih=$k ;;
      draft) id=$k ;;
    esac
  done

  (( ia > 0 )) || die "approved is missing"
  [[ ${TVT[ia]} == t ]] || die "approved must be boolean true"
  (( is > 0 )) || die "state is missing"
  [[ ${TVT[is]} == s ]] || die "state must be a string"
  decode $(( TVS[is] + 1 )) $(( TVE[is] - 1 ))
  [[ $DEC == ready ]] || die "state must equal \"ready\""
  (( ih > 0 )) || die "history is missing"
  [[ ${TVT[ih]} == a ]] || die "history must be an array"

  OUT="{"
  for (( k = 1; k <= ${#TK}; k++ )); do
    (( k == id )) && continue
    if (( first )); then first=0; else OUT+=","; fi
    OUT+=${(j::)C[TKS[k],TKE[k]]}":"
    if (( k == is )); then
      OUT+='"active"'
    elif (( k == ih )); then
      if (( TAC[k] == 0 )); then
        OUT+='["active"]'
      else
        local hs=${TVS[k]} he=$(( TVE[k] - 1 ))
        OUT+=${(j::)C[hs,he]}',"active"]'
      fi
    else
      OUT+=${(j::)C[TVS[k],TVE[k]]}
    fi
  done
  OUT+="}"
  OUT=${LEAD}${OUT}${TAIL}

  # Acquire the writer lock (atomic create; fails if another writer holds it).
  set -o noclobber
  if ! : > "$LOCK" 2>/dev/null; then
    set +o noclobber
    die "another writer holds ticket.json.lock"
  fi
  set +o noclobber
  LOCKED=1

  # Make sure the file did not change between reading and locking.
  fresh=$(cat -- "$TICKET"; print -rn -- .) || die "cannot re-read ticket.json"
  fresh=${fresh%.}
  [[ $fresh == "$RAW" ]] || die "ticket.json changed while processing"

  print -rn -- "$OUT" >| "$TICKET" || {
    print -rn -- "$RAW" >| "$TICKET"
    die "write failed; original content restored"
  }

  fresh=$(cat -- "$TICKET"; print -rn -- .) || die "cannot verify ticket.json"
  fresh=${fresh%.}
  [[ $fresh == "$OUT" ]] || {
    print -rn -- "$RAW" >| "$TICKET"
    die "verification failed; original content restored"
  }
  return 0
}

main "$@"
exit 0
