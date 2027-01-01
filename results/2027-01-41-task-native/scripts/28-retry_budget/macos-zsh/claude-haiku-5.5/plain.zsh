#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Sets top-level "attempts" to 6 in ROOT/worker.json when "active" is true.
# Validates the whole flat JSON object first; writes only after all checks pass.

export LC_ALL=C

die() {
  print -r -- "solution.zsh: error: $*" >&2
  exit 1
}

# take RE: if $rest starts with a match of RE, set TOK to it and consume it.
take() {
  local n
  if [[ $rest =~ $1 ]]; then
    TOK=$MATCH
    n=${#TOK}
    rest=${rest:$n}
    return 0
  fi
  return 1
}

# decode_key RAW: decode a JSON key into DEC (ASCII only, \uXXXX allowed).
decode_key() {
  local s=$1 out='' c hex n
  DEC=''
  while [[ -n $s ]]; do
    if [[ $s == \\u* ]]; then
      hex=${s:2:4}
      [[ $hex =~ '^[0-9A-Fa-f]{4}$' ]] || return 1
      n=$(( 16#$hex ))
      (( n >= 1 && n <= 127 )) || return 1
      printf -v c "\\$(printf '%03o' $n)"
      out+=$c
      s=${s:6}
    elif [[ $s == \\* ]]; then
      return 1
    else
      c=${s:0:1}
      [[ $c =~ '^[ -~]$' ]] || return 1
      out+=$c
      s=${s:1}
    fi
  done
  DEC=$out
  return 0
}

(( $# >= 1 )) || die "usage: solution.zsh ROOT"
root=$1

[[ -d $root ]] || die "ROOT is not a directory"
file=$root/worker.json
[[ -f $file && ! -L $file && -r $file ]] || die "worker.json missing or unreadable"

if (( $(tr -d '\000' < "$file" | wc -c) != $(wc -c < "$file") )); then
  die "NUL byte in worker.json"
fi

raw=$(cat -- "$file" && printf x) || die "cannot read worker.json"
content=${raw%x}
rest=$content

WS=$' \t\r\n'
STR='"([^"\\]|\\.)*"'
NUM='-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?'

typeset -A seen
activeFound=0; activeTok=''; activeType=''
attFound=0; attTok=''; attType=''; attOff=0

take "^[${WS}]*" || die "internal error"
take '^\{' || die "not a JSON object"
take "^[${WS}]*" || die "internal error"

if ! take '^\}'; then
  while :; do
    take "^${STR}" || die "invalid key"
    decode_key "${TOK:1:-1}" || die "invalid or non-ASCII key"
    key=$DEC
    [[ -z ${seen[k$key]+x} ]] || die "duplicate key"
    seen[k$key]=1

    take "^[${WS}]*" || die "internal error"
    take '^:' || die "expected ':'"
    take "^[${WS}]*" || die "internal error"

    voff=$(( ${#content} - ${#rest} ))
    if take '^(true|false|null)'; then
      vtype=lit
    elif take "^${NUM}"; then
      vtype=num
    elif take "^${STR}"; then
      vtype=str
    else
      die "invalid value"
    fi
    vtok=$TOK

    if [[ $key == active ]]; then
      activeFound=1; activeTok=$vtok; activeType=$vtype
    fi
    if [[ $key == attempts ]]; then
      attFound=1; attTok=$vtok; attType=$vtype; attOff=$voff
    fi

    take "^[${WS}]*" || die "internal error"
    if take '^,'; then
      take "^[${WS}]*" || die "internal error"
      continue
    elif take '^\}'; then
      break
    else
      die "expected ',' or '}'"
    fi
  done
fi

take "^[${WS}]*" || die "internal error"
[[ -z $rest ]] || die "trailing data after JSON object"

(( activeFound )) || die "missing required field 'active'"
[[ $activeType == lit && ( $activeTok == true || $activeTok == false ) ]] \
  || die "'active' must be a boolean"

# active is false: nothing else to do.
[[ $activeTok == true ]] || exit 0

(( attFound )) || die "missing required field 'attempts'"
[[ $attType == num ]] || die "'attempts' must be an integer"
[[ $attTok =~ '^-?(0|[1-9][0-9]*)$' ]] || die "'attempts' must be an integer"

# Already 6: nothing to change.
if [[ $attTok == 6 ]]; then
  exit 0
fi

new="${content:0:$attOff}6${content:$(( attOff + ${#attTok} ))}"
printf '%s' "$new" >| "$file" || die "failed to write worker.json"
exit 0
