#!/bin/zsh
# Usage: /bin/zsh -f solution.zsh ROOT ID
# Sets the state field of the unique jobs.tsv record whose id equals ID to "done".
emulate -L zsh
export LC_ALL=C
setopt no_unset

die() { print -u2 -- "error: $*"; exit 1 }

if (( $# != 2 )); then
  print -u2 -- "usage: solution.zsh ROOT ID"
  exit 2
fi
root=$1
id=$2

[[ -d $root && ! -L $root ]] || die "ROOT must be a real directory"
file=$root/jobs.tsv
[[ -f $file && ! -L $file ]] || die "jobs.tsv must be a regular file"
[[ -r $file && -w $file ]] || die "jobs.tsv must be readable and writable"

iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null 2>&1 || die "jobs.tsv is not valid UTF-8"

nuls=$(tr -cd '\000' < "$file" | wc -c) || die "cannot read jobs.tsv"
nuls=${nuls//[[:space:]]/}
(( nuls == 0 )) || die "jobs.tsv contains NUL bytes"

content=$(cat -- "$file" && print -rn -- x) || die "cannot read jobs.tsv"
content=${content%x}
[[ -n $content ]] || die "jobs.tsv is empty"

chars=( ${(s::)content} )
n=${#chars}

# parse_field POS: sets F_VAL (decoded), F_Q (quoted 0/1), F_S, F_E (raw span [F_S,F_E)),
# F_TERM (tab|lf|eof) and F_NEXT (position after the terminator).
parse_field() {
  local p=$1 q c val=""
  F_S=$p
  if (( p <= n )) && [[ ${chars[p]} == '"' ]]; then
    F_Q=1
    q=$(( p + 1 ))
    while true; do
      (( q <= n )) || die "unterminated quoted field"
      c=${chars[q]}
      if [[ $c == '"' ]]; then
        if (( q < n )) && [[ ${chars[q+1]} == '"' ]]; then
          val+='"'
          q=$(( q + 2 ))
        else
          q=$(( q + 1 ))
          break
        fi
      else
        val+=$c
        q=$(( q + 1 ))
      fi
    done
    F_E=$q
  else
    F_Q=0
    q=$p
    while (( q <= n )); do
      c=${chars[q]}
      if [[ $c == $'\t' || $c == $'\n' ]]; then
        break
      fi
      if [[ $c == $'\r' ]]; then
        if (( q < n )) && [[ ${chars[q+1]} == $'\n' ]]; then
          break
        fi
        die "bare carriage return in unquoted field"
      fi
      [[ $c == '"' ]] && die "double quote in unquoted field"
      val+=$c
      q=$(( q + 1 ))
    done
    F_E=$q
  fi
  F_VAL=$val

  if (( F_E > n )); then
    F_TERM=eof
    F_NEXT=$F_E
  else
    c=${chars[F_E]}
    if [[ $c == $'\t' ]]; then
      F_TERM=tab
      F_NEXT=$(( F_E + 1 ))
    elif [[ $c == $'\n' ]]; then
      F_TERM=lf
      F_NEXT=$(( F_E + 1 ))
    elif [[ $c == $'\r' ]] && (( F_E < n )) && [[ ${chars[F_E+1]} == $'\n' ]]; then
      F_TERM=lf
      F_NEXT=$(( F_E + 2 ))
    else
      die "malformed field terminator"
    fi
  fi
}

# parse_record POS: fills R_VALS, R_S, R_E, R_Q arrays and R_NEXT.
parse_record() {
  local p=$1
  R_VALS=(); R_S=(); R_E=(); R_Q=()
  while true; do
    parse_field "$p"
    R_VALS+=("$F_VAL")
    R_S+=("$F_S")
    R_E+=("$F_E")
    R_Q+=("$F_Q")
    p=$F_NEXT
    [[ $F_TERM == tab ]] || break
  done
  R_NEXT=$p
}

# Header
parse_record 1
hdr=("${R_VALS[@]}")
W=${#hdr[@]}
(( W >= 2 )) || die "header needs at least id and state columns"

ID_COL=0
STATE_COL=0
for (( i = 1; i <= W; i++ )); do
  h=${hdr[i]}
  [[ -n $h ]] || die "empty header name"
  for (( j = 1; j < i; j++ )); do
    [[ ${hdr[j]} == "$h" ]] && die "duplicate header name"
  done
  [[ $h == id ]] && ID_COL=$i
  [[ $h == state ]] && STATE_COL=$i
done
(( ID_COL > 0 )) || die "header lacks id column"
(( STATE_COL > 0 )) || die "header lacks state column"

# Data records
MATCH=0
MS=0; ME=0; MQ=0; MSTATE=""
p=$R_NEXT
while (( p <= n )); do
  parse_record "$p"
  p=$R_NEXT
  (( ${#R_VALS[@]} == W )) || die "row width mismatch"
  if [[ ${R_VALS[ID_COL]} == "$id" ]]; then
    MATCH=$(( MATCH + 1 ))
    MS=${R_S[STATE_COL]}
    ME=${R_E[STATE_COL]}
    MQ=${R_Q[STATE_COL]}
    MSTATE=${R_VALS[STATE_COL]}
  fi
done

(( MATCH == 1 )) || die "expected exactly one matching record, found $MATCH"

if [[ $MSTATE == done ]]; then
  exit 0
fi

if (( MQ )); then
  new='"done"'
else
  new='done'
fi

out="${(j::)chars[1,MS-1]}${new}${(j::)chars[ME,n]}"
printf '%s' "$out" >| "$file" || die "write failed"
exit 0
