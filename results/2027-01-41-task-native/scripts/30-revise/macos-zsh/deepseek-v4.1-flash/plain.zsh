#!/bin/zsh
# Replace exactly one nonoverlapping literal OLD in ROOT/message.txt with NEW.

typeset -gi _cm_count=0

count_matches() {
  local rest=$1 needle=$2 n=${#2}
  local count=0 pre
  while true; do
    pre=${rest%%"$needle"*}
    if (( ${#pre} == ${#rest} )); then
      break
    fi
    (( count++ ))
    if (( count > 1 )); then
      break
    fi
    rest=${rest:$(( ${#pre} + n ))}
  done
  _cm_count=$count
}

main() {
  emulate -L zsh
  export LC_ALL=C

  if (( $# != 3 )); then
    print -u2 -- "usage: solution.zsh ROOT OLD NEW"
    return 1
  fi

  local root=$1 old=$2 new=$3

  if [[ -z "$old" ]]; then
    print -u2 -- "OLD must be nonempty"
    return 1
  fi

  if ! printf '%s' "$root" | iconv -f UTF-8 -t UTF-16 > /dev/null 2>&1; then
    print -u2 -- "ROOT is not valid UTF-8"
    return 1
  fi

  if [[ -z "$root" || ! -d "$root" || -L "$root" ]]; then
    print -u2 -- "ROOT must be a directory"
    return 1
  fi

  local file="$root/message.txt"
  if [[ ! -f "$file" || -L "$file" || ! -r "$file" || ! -w "$file" ]]; then
    print -u2 -- "message.txt must be a regular readable and writable file"
    return 1
  fi

  if ! printf '%s' "$old" | iconv -f UTF-8 -t UTF-16 > /dev/null 2>&1; then
    print -u2 -- "OLD is not valid UTF-8"
    return 1
  fi
  if ! printf '%s' "$new" | iconv -f UTF-8 -t UTF-16 > /dev/null 2>&1; then
    print -u2 -- "NEW is not valid UTF-8"
    return 1
  fi
  if ! iconv -f UTF-8 -t UTF-16 < "$file" > /dev/null 2>&1; then
    print -u2 -- "message.txt is not valid UTF-8"
    return 1
  fi

  local -a segs
  local seg st fd
  exec {fd}<"$file" || {
    print -u2 -- "cannot open message.txt"
    return 1
  }
  while true; do
    seg=
    IFS= read -r -d '' seg <&$fd
    st=$?
    if (( st == 0 )); then
      segs+=("$seg")
    elif (( st == 1 )); then
      segs+=("$seg")
      break
    else
      exec {fd}<&-
      print -u2 -- "error reading message.txt"
      return 1
    fi
  done
  exec {fd}<&-

  local nsegs=${#segs} total=0 c i
  for (( i = 1; i <= nsegs; i++ )); do
    count_matches "${segs[i]}" "$old"
    c=$_cm_count
    (( total += c ))
    if (( total > 1 )); then
      print -u2 -- "OLD must occur exactly once (nonoverlapping)"
      return 1
    fi
  done
  if (( total != 1 )); then
    print -u2 -- "OLD must occur exactly once (nonoverlapping)"
    return 1
  fi

  local oldlen=${#old} target=0 pre replaced=
  for (( i = 1; i <= nsegs; i++ )); do
    seg=${segs[i]}
    pre=${seg%%"$old"*}
    if (( ${#pre} != ${#seg} )); then
      target=$i
      replaced="${pre}${new}${seg:$(( ${#pre} + oldlen ))}"
      break
    fi
  done

  if (( target == 0 )); then
    print -u2 -- "OLD must occur exactly once (nonoverlapping)"
    return 1
  fi

  local j
  {
    for (( j = 1; j <= nsegs; j++ )); do
      if (( j == target )); then
        printf '%s' "$replaced" || return 1
      else
        printf '%s' "${segs[j]}" || return 1
      fi
      if (( j < nsegs )); then
        printf '\0' || return 1
      fi
    done
  } > "$file" || {
    print -u2 -- "failed to write message.txt"
    return 1
  }

  return 0
}

main "$@"
exit $?
