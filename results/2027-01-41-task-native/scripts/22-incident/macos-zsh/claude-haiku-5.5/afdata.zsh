#!/bin/zsh -f
# Reconcile the phase of one alert in ROOT/ticket.json.
# Usage: solution.zsh ROOT [ARGS...]
# Exit 0 on success (including no change); nonzero on invalid input with
# every file left unchanged.

export LC_ALL=C

AFDATA=${AFDATA_BIN:-afdata}
ROOT=$1
TMP=""

fail() {
  print -u2 -r -- "error: $1"
  exit 1
}

cleanup() {
  if [[ -n $TMP ]]; then rm -f -- "$TMP"; fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

[[ $# -ge 1 ]] || fail "usage: solution.zsh ROOT"
[[ -n $ROOT ]] || fail "ROOT is empty"
[[ -d $ROOT && ! -L $ROOT ]] || fail "ROOT is not a directory"

# Input file check: regular file, not a link.
need_file() {
  [[ -f $1 && ! -L $1 ]] || fail "missing or non-regular file: $2"
}

# Print true or false for a boolean at JSON pointer $2 in file $1.
bool_at() {
  local out
  out=$("$AFDATA" read "$1" "$2" --raw --require-type boolean) || fail "invalid boolean $2 in $3"
  case $out in
    true|false) print -r -- "$out" ;;
    *) fail "invalid boolean $2 in $3" ;;
  esac
}

# Decode a JSON string body (without quotes) into DEC.
# Fails on non-ASCII decoded content or malformed escapes.
decode_key() {
  local r=$1 k=1 m=${#1} c h cp ch out=""
  DEC=""
  while (( k <= m )); do
    c=${r[k]}
    if [[ $c == '\' ]]; then
      (( k++ ))
      c=${r[k]}
      case $c in
        '"'|'\'|/) out+=$c ;;
        b) out+=$'\b' ;;
        f) out+=$'\f' ;;
        n) out+=$'\n' ;;
        r) out+=$'\r' ;;
        t) out+=$'\t' ;;
        u)
          h=${r[k+1,k+4]}
          [[ $h == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
          cp=$((16#$h))
          (( cp >= 1 && cp < 128 )) || return 1
          printf -v ch "\\$(printf '%03o' $cp)"
          out+=$ch
          (( k += 4 ))
          ;;
        *) return 1 ;;
      esac
    elif [[ $c == [$'\x80'-$'\xff'] ]]; then
      return 1
    else
      out+=$c
    fi
    (( k++ ))
  done
  DEC=$out
  return 0
}

# Scan a top-level JSON object text $1 (bytes). Sets PH_S and PH_E to the
# byte span of the top-level "phase" value (quotes included) and PH_N to the
# number of such members. Returns 1 on structural problems or non-ASCII keys.
scan_doc() {
  local s=$1 n i c j k raw kname
  local -a st
  local ek=0 pend=0 root=0
  PH_S=0; PH_E=0; PH_N=0
  n=${#s}
  i=1
  while (( i <= n )); do
    c=${s[i]}
    case $c in
      ' '|$'\t'|$'\r'|$'\n') (( i++ )); continue ;;
    esac
    if (( pend )) && [[ $c != ':' && $c != '"' ]]; then
      return 1
    fi
    case $c in
      '{'|'[')
        if (( ${#st} == 0 )); then
          [[ $c == '{' ]] || return 1
          (( root )) && return 1
          root=1
        fi
        st+=("$c")
        if [[ $c == '{' ]]; then ek=1; else ek=0; fi
        (( i++ ))
        ;;
      '}'|']')
        (( ${#st} > 0 )) || return 1
        k=${st[-1]}
        if [[ $c == '}' ]]; then [[ $k == '{' ]] || return 1; else [[ $k == '[' ]] || return 1; fi
        st[-1]=()
        ek=0
        (( i++ ))
        ;;
      ',')
        (( ${#st} > 0 )) || return 1
        if [[ ${st[-1]} == '{' ]]; then ek=1; else ek=0; fi
        (( i++ ))
        ;;
      ':')
        (( ${#st} > 0 )) && [[ ${st[-1]} == '{' ]] || return 1
        ek=0
        (( i++ ))
        ;;
      '"')
        j=$((i+1))
        while :; do
          (( j <= n )) || return 1
          k=${s[j]}
          if [[ $k == '\' ]]; then
            (( j += 2 ))
          elif [[ $k == '"' ]]; then
            break
          else
            [[ $k == [$'\x01'-$'\x1f'] ]] && return 1
            (( j++ ))
          fi
        done
        raw=${s[i+1,j-1]}
        if (( ek )) && (( ${#st} > 0 )) && [[ ${st[-1]} == '{' ]]; then
          decode_key "$raw" || return 1
          kname=$DEC
          ek=0
          if (( ${#st} == 1 )) && [[ $kname == phase ]]; then pend=1; fi
        else
          if (( pend )); then
            PH_S=$i; PH_E=$j; PH_N=$((PH_N + 1)); pend=0
          fi
          ek=0
        fi
        i=$((j + 1))
        ;;
      *)
        j=$i
        while (( j <= n )); do
          k=${s[j]}
          case $k in
            ' '|$'\t'|$'\r'|$'\n'|','|'}'|']'|':'|'"'|'{'|'[') break ;;
          esac
          (( j++ ))
        done
        (( j > i )) || return 1
        ek=0
        i=$j
        ;;
    esac
  done
  (( pend == 0 )) || return 1
  (( ${#st} == 0 && root == 1 )) || return 1
  (( PH_N == 1 )) || return 1
  return 0
}

# ---- Phase of the ticket ----
T=$ROOT/ticket.json
need_file "$T" "ticket.json"

"$AFDATA" read "$T" /phase --raw --require-type string >/dev/null || fail "ticket phase must be a string"
cur=""
for p in closed open paged; do
  r=$("$AFDATA" bool equals "$T" /phase --equals-json "\"$p\"" --raw) || fail "ticket phase invalid"
  case $r in
    true) cur=$p ;;
    false) ;;
    *) fail "ticket phase invalid" ;;
  esac
done
[[ -n $cur ]] || fail "ticket phase must be open, paged or closed"

if [[ $cur == closed ]]; then
  exit 0
fi

# ---- Target phase ----
S=$ROOT/signals.json
need_file "$S" "signals.json"
critical=$(bool_at "$S" /critical "signals.json") || exit 1
muted=$(bool_at "$S" /muted "signals.json") || exit 1

if [[ $muted == true ]]; then
  target=open
elif [[ $critical == true ]]; then
  target=paged
else
  E=$ROOT/east.json
  W=$ROOT/west.json
  need_file "$E" "east.json"
  need_file "$W" "west.json"
  east_down=$(bool_at "$E" /down "east.json") || exit 1
  west_down=$(bool_at "$W" /down "west.json") || exit 1
  if [[ $east_down == true && $west_down == true ]]; then
    target=paged
  else
    target=open
  fi
fi

if [[ $cur == "$target" ]]; then
  exit 0
fi

# Transition paged -> open needs an acknowledgement; open -> paged needs none.
if [[ $cur == paged && $target == open ]]; then
  ack=$(bool_at "$T" /acknowledged "ticket.json") || exit 1
  [[ $ack == true ]] || fail "paged alert not acknowledged"
fi

# ---- Byte-preserving edit of the top-level phase value ----
s=$(cat -- "$T" && printf x) || fail "cannot read ticket.json"
s=${s%x}
scan_doc "$s" || fail "ticket.json has unsupported structure"
(( PH_N == 1 )) || fail "phase not found once"

n=${#s}
new="${s[1,PH_S-1]}\"$target\"${s[PH_E+1,n]}"

TMP=$(mktemp "${TMPDIR:-/tmp}/ticket.XXXXXX") || fail "cannot create temporary file"
printf '%s' "$new" > "$TMP" || fail "cannot write temporary file"
"$AFDATA" get "$TMP" --input-format json >/dev/null || fail "staged document invalid"
staged=$("$AFDATA" bool equals "$TMP" /phase --equals-json "\"$target\"" --raw --input-format json) || fail "staged phase invalid"
[[ $staged == true ]] || fail "staged phase mismatch"
cat -- "$TMP" > "$T" || fail "cannot update ticket.json"
exit 0
