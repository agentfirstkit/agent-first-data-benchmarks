#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Upgrades legacy "mode" values of app.json and worker.json to "modern"
# when release.json has authorized == true and every legacy service has ready == true.
emulate -L zsh
export LC_ALL=C

# Printable ASCII 0x20..0x7E, index = code - 31.
PRINTABLE=' !"#$%&'\''()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\]^_`abcdefghijklmnopqrstuvwxyz{|}~'

die() {
  print -r -- "error: $*" >&2
  exit 1
}

# ---- Minimal strict JSON parser (byte based, C locale) ----------------------
typeset -g J="" N=0 P=1
typeset -g V_type="" V_start=0 V_end=0 V_str=""
typeset -g S_bad=0
typeset -gA TT TS TE TV

j_ws() {
  local c
  while (( P <= N )); do
    c=${J[P]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') P=$((P+1)) ;;
      *) break ;;
    esac
  done
  return 0
}

# Parses a string at P. Sets V_str (decoded) and S_bad (1 if any decoded
# character is outside printable ASCII).
j_string() {
  local c n out="" hex code
  S_bad=0
  (( P <= N )) && [[ ${J[P]} == '"' ]] || return 1
  P=$((P+1))
  while true; do
    (( P <= N )) || return 1
    c=${J[P]}
    if [[ $c == '"' ]]; then
      P=$((P+1))
      break
    elif [[ $c == '\' ]]; then
      (( P+1 <= N )) || return 1
      n=${J[P+1]}
      case $n in
        '"'|'\'|/) out+=$n; P=$((P+2)) ;;
        b|f|n|r|t) out+=$'\x01'; S_bad=1; P=$((P+2)) ;;
        u)
          hex=${J[P+2,P+5]}
          (( ${#hex} == 4 )) || return 1
          [[ $hex == [[:xdigit:]][[:xdigit:]][[:xdigit:]][[:xdigit:]] ]] || return 1
          (( code = 16#$hex ))
          if (( code >= 32 && code <= 126 )); then
            out+=${PRINTABLE[code-31]}
          else
            out+=$'\x01'
            S_bad=1
          fi
          P=$((P+6)) ;;
        *) return 1 ;;
      esac
    else
      if [[ $c < ' ' ]]; then
        return 1
      fi
      if [[ $c > '~' ]]; then
        S_bad=1
      fi
      out+=$c
      P=$((P+1))
    fi
  done
  V_str=$out
  return 0
}

j_number() {
  local c
  c=${J[P]}
  if [[ $c == '-' ]]; then P=$((P+1)); fi
  (( P <= N )) || return 1
  c=${J[P]}
  if [[ $c == 0 ]]; then
    P=$((P+1))
  elif [[ $c == [1-9] ]]; then
    while (( P <= N )) && [[ ${J[P]} == [0-9] ]]; do P=$((P+1)); done
  else
    return 1
  fi
  if (( P <= N )) && [[ ${J[P]} == '.' ]]; then
    P=$((P+1))
    (( P <= N )) && [[ ${J[P]} == [0-9] ]] || return 1
    while (( P <= N )) && [[ ${J[P]} == [0-9] ]]; do P=$((P+1)); done
  fi
  if (( P <= N )) && [[ ${J[P]} == [eE] ]]; then
    P=$((P+1))
    if (( P <= N )) && [[ ${J[P]} == [+-] ]]; then P=$((P+1)); fi
    (( P <= N )) && [[ ${J[P]} == [0-9] ]] || return 1
    while (( P <= N )) && [[ ${J[P]} == [0-9] ]]; do P=$((P+1)); done
  fi
  return 0
}

j_lit() {
  local w=$1 L=${#1}
  [[ ${J[P,P+L-1]} == "$w" ]] || return 1
  P=$((P+L))
  return 0
}

# Parses any value at P. Sets V_type, V_start, V_end (V_str for strings).
j_value() {
  local c vs=$P vt
  (( P <= N )) || return 1
  c=${J[P]}
  case $c in
    '{') j_object 0 || return 1; vt=object ;;
    '[') j_array || return 1; vt=array ;;
    '"') j_string || return 1; vt=string ;;
    t) j_lit true || return 1; vt=true ;;
    f) j_lit false || return 1; vt=false ;;
    n) j_lit null || return 1; vt=null ;;
    '-'|[0-9]) j_number || return 1; vt=number ;;
    *) return 1 ;;
  esac
  V_type=$vt
  V_start=$vs
  V_end=$((P-1))
  return 0
}

# Parses an object at P. $1 = 1 for the top-level object (records members).
j_object() {
  local top=$1 key vt vs ve vstr
  local -A seen
  P=$((P+1))
  j_ws
  if (( P <= N )) && [[ ${J[P]} == '}' ]]; then
    P=$((P+1))
    return 0
  fi
  while true; do
    j_ws
    j_string || return 1
    key=$V_str
    (( S_bad == 0 )) || return 1
    (( ${+seen[$key]} == 0 )) || return 1
    seen[$key]=1
    j_ws
    (( P <= N )) && [[ ${J[P]} == ':' ]] || return 1
    P=$((P+1))
    j_ws
    j_value || return 1
    vt=$V_type; vs=$V_start; ve=$V_end; vstr=$V_str
    if (( top )); then
      TT[$key]=$vt
      TS[$key]=$vs
      TE[$key]=$ve
      TV[$key]=$vstr
    fi
    j_ws
    (( P <= N )) || return 1
    case ${J[P]} in
      ',') P=$((P+1)) ;;
      '}') P=$((P+1)); return 0 ;;
      *) return 1 ;;
    esac
  done
}

j_array() {
  P=$((P+1))
  j_ws
  if (( P <= N )) && [[ ${J[P]} == ']' ]]; then
    P=$((P+1))
    return 0
  fi
  while true; do
    j_ws
    j_value || return 1
    j_ws
    (( P <= N )) || return 1
    case ${J[P]} in
      ',') P=$((P+1)) ;;
      ']') P=$((P+1)); return 0 ;;
      *) return 1 ;;
    esac
  done
}

# Parses a whole document that must be one object. Sets TT/TS/TE/TV.
j_parse_top() {
  J=$1
  N=${#J}
  P=1
  TT=(); TS=(); TE=(); TV=()
  j_ws
  (( P <= N )) && [[ ${J[P]} == '{' ]] || return 1
  j_object 1 || return 1
  j_ws
  (( P > N )) || return 1
  return 0
}

# ---- File helpers -----------------------------------------------------------
# Loads a regular non-link file byte-exactly into FILE_TXT.
load_file() {
  local f=$1 t
  [[ -f $f && ! -L $f && -r $f ]] || return 1
  LC_ALL=C tr -d '\000' < "$f" | cmp -s - "$f" || return 1
  t=$(cat -- "$f" && print -rn -- x) || return 1
  FILE_TXT=${t%x}
  return 0
}

# ---- Main -------------------------------------------------------------------
ROOT=${1-}
[[ -n $ROOT ]] || die "usage: solution.zsh ROOT"
[[ -d $ROOT && ! -L $ROOT ]] || die "ROOT is not a directory: $ROOT"

load_file "$ROOT/release.json" || die "cannot read release.json"
j_parse_top "$FILE_TXT" || die "release.json is not a valid JSON object"
case ${TT[authorized]-} in
  true) ;;
  false) exit 0 ;;
  *) die "release.json authorized must be a boolean" ;;
esac

typeset -A SVC_TXT SVC_S SVC_E SVC_LEG
for svc in app worker; do
  load_file "$ROOT/$svc.json" || die "cannot read $svc.json"
  j_parse_top "$FILE_TXT" || die "$svc.json is not a valid JSON object"
  [[ ${TT[mode]-} == string ]] || die "$svc.json mode must be a string"
  case ${TV[mode]} in
    modern)
      SVC_LEG[$svc]=0 ;;
    legacy)
      [[ ${TT[ready]-} == true ]] || die "$svc.json legacy service must have ready true"
      SVC_LEG[$svc]=1 ;;
    *) die "$svc.json mode must be legacy or modern" ;;
  esac
  SVC_TXT[$svc]=$FILE_TXT
  SVC_S[$svc]=${TS[mode]}
  SVC_E[$svc]=${TE[mode]}
done

# Both files validated; now write only the legacy ones.
for svc in app worker; do
  (( SVC_LEG[$svc] )) || continue
  txt=${SVC_TXT[$svc]}
  vs=${SVC_S[$svc]}
  ve=${SVC_E[$svc]}
  new="${txt[1,vs-1]}\"modern\"${txt[ve+1,-1]}"
  print -rn -- "$new" >| "$ROOT/$svc.json" || die "cannot write $svc.json"
done

exit 0
