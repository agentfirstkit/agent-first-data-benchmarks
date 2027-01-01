#!/bin/zsh -f
# Reconcile ROOT/state.json after a deployment vote (ROOT/a.json, b.json, c.json).
#
# Usage: /bin/zsh -f solution.zsh ROOT
#
# - state.frozen == true      : succeed, reading no votes and writing nothing.
# - any veto == true          : fail (exit 1), nothing written.
# - approvals < 2             : succeed, nothing written.
# - approvals >= 2 (majority) : state.channel must be an existing string; its value
#                               is replaced by "stable" in place, all other bytes kept.
# All four files are strictly validated (JSON, top-level object, boolean fields)
# before anything is written.

export LC_ALL=C
setopt extendedglob
FUNCNEST=20000

typeset -g R='' DOC='' NTOT=0 VTYPE='' SVAL=''
typeset -gA KT KS KE
typeset -g CTRL=$'\1\2\3\4\5\6\7\10\11\12\13\14\15\16\17\20\21\22\23\24\25\26\27\30\31\32\33\34\35\36\37'
typeset -g WS=$' \t\n\r'

die() {
  print -r -- "solution.zsh: error: $*" >&2
  exit 1
}

# ---- strict JSON parser over bytes ----
# R holds the unparsed remainder of the document; consumed bytes = NTOT - ${#R}.

_ws() {
  R=${R##[$WS]#}
  return 0
}

_number() {
  local tok
  tok=${R%%[^0-9.eE+-]*}
  [[ $tok == (-|)(0|[1-9][0-9]#)(|.[0-9]##)(|[eE](+|-|)[0-9]##) ]] || return 1
  R=${R#"$tok"}
  VTYPE=number
  return 0
}

_lit() {
  local w=$1
  [[ $R == "$w"* ]] || return 1
  R=${R#"$w"}
  VTYPE=$w
  return 0
}

# Parses a JSON string at R; sets SVAL to the decoded key/value.
_string() {
  local run c h code ch out=''
  [[ ${R[1]} == '"' ]] || return 1
  R=${R#?}
  while true; do
    run=${R%%[\"\\$CTRL]*}
    out+=$run
    R=${R#"$run"}
    c=${R[1]}
    case $c in
      '"')
        R=${R#?}
        SVAL=$out
        VTYPE=string
        return 0
        ;;
      '\')
        R=${R#?}
        c=${R[1]}
        R=${R#?}
        case $c in
          '"') out+='"' ;;
          '\') out+='\' ;;
          /) out+='/' ;;
          b|f|n|r|t) out+=$'\177' ;;
          u)
            h=${R[1,4]}
            [[ $h == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
            code=$(( 16#$h ))
            R=${R#????}
            if (( code >= 32 && code < 127 )); then
              printf -v ch '\\%03o' $code
              printf -v ch "$ch"
              out+=$ch
            else
              out+=$'\177'
            fi
            ;;
          *) return 1 ;;
        esac
        ;;
      *) return 1 ;;
    esac
  done
}

_array() {
  [[ ${R[1]} == '[' ]] || return 1
  R=${R#?}
  _ws
  if [[ ${R[1]} == ']' ]]; then
    R=${R#?}
    VTYPE=array
    return 0
  fi
  while true; do
    _value || return 1
    _ws
    case ${R[1]} in
      ,) R=${R#?} ;;
      ']') R=${R#?}; VTYPE=array; return 0 ;;
      *) return 1 ;;
    esac
    _ws
  done
}

# $1 = 1 records the members of this object into KT/KS/KE (top level only)
_object() {
  local rec=$1 key start k
  [[ ${R[1]} == '{' ]] || return 1
  R=${R#?}
  _ws
  if [[ ${R[1]} == '}' ]]; then
    R=${R#?}
    VTYPE=object
    return 0
  fi
  while true; do
    _ws
    [[ ${R[1]} == '"' ]] || return 1
    _string || return 1
    key=$SVAL
    _ws
    [[ ${R[1]} == ':' ]] || return 1
    R=${R#?}
    _ws
    start=$(( NTOT - ${#R} ))
    _value || return 1
    if (( rec )); then
      k="k$key"
      (( ${+KT[$k]} )) && return 1
      KT[$k]=$VTYPE
      KS[$k]=$start
      KE[$k]=$(( NTOT - ${#R} ))
    fi
    _ws
    case ${R[1]} in
      ,) R=${R#?} ;;
      '}') R=${R#?}; VTYPE=object; return 0 ;;
      *) return 1 ;;
    esac
  done
}

_value() {
  _ws
  case ${R[1]} in
    '{') _object 0 ;;
    '[') _array ;;
    '"') _string ;;
    t) _lit true ;;
    f) _lit false ;;
    n) _lit null ;;
    '-'|[0-9]) _number ;;
    *) return 1 ;;
  esac
}

# parse_doc FILE : strictly validates FILE as a JSON object; sets R NTOT KT KS KE.
parse_doc() {
  local f=$1 data nul
  [[ -f $f && ! -L $f && -r $f ]] || return 1
  data=$(cat < "$f" && printf x) || return 1
  data=${data%x}
  nul=$(tr -cd '\000' < "$f" | wc -c) || return 1
  nul=${nul//[^0-9]/}
  [[ -z $nul || $nul == 0 ]] || return 1
  iconv -f UTF-8 -t UTF-8 < "$f" > /dev/null 2>&1 || return 1
  DOC=$data
  R=$data
  NTOT=${#R}
  KT=()
  KS=()
  KE=()
  _ws
  _object 1 || return 1
  _ws
  [[ -z $R ]] || return 1
  return 0
}

# member_type NAME : prints the literal type of a top-level member ("" if absent)
member_type() { print -r -- "${KT[k$1]-}"; }

main() {
  local root=$1 st f ap=0 vt=0 av vv new cs ce
  [[ $# -ge 1 ]] || die "usage: solution.zsh ROOT"
  [[ -d $root && ! -L $root ]] || die "ROOT is not a directory: $root"

  st=$root/state.json
  parse_doc "$st" || die "invalid state.json"

  case $(member_type frozen) in
    true) exit 0 ;;
    false) ;;
    *) die "state.json: frozen must be a boolean" ;;
  esac

  for f in a b c; do
    parse_doc "$root/$f.json" || die "invalid $f.json"
    av=$(member_type approve)
    vv=$(member_type veto)
    case $av in true|false) ;; *) die "$f.json: approve must be a boolean" ;; esac
    case $vv in true|false) ;; *) die "$f.json: veto must be a boolean" ;; esac
    [[ $av == true ]] && ap=$(( ap + 1 ))
    [[ $vv == true ]] && vt=$(( vt + 1 ))
  done

  (( vt == 0 )) || die "vetoed; state.json left unchanged"
  (( ap >= 2 )) || exit 0

  # majority: re-read state.json, then require a top-level string channel
  parse_doc "$st" || die "invalid state.json"
  [[ $(member_type channel) == string ]] || die "state.json: channel must be an existing string"
  cs=${KS[kchannel]}
  ce=${KE[kchannel]}
  new="${DOC[1,cs]}\"stable\"${DOC[ce+1,-1]}"
  if [[ $new == "$DOC" ]]; then
    exit 0
  fi
  printf '%s' "$new" > "$st" || die "cannot write state.json"
  exit 0
}

main "$@"
