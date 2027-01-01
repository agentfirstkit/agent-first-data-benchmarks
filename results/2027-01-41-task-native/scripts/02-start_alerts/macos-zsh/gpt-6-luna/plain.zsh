#!/bin/zsh
# Enable delivery.alerts.enabled in ROOT/monitor.toml, preserving all other bytes.
emulate -L zsh
setopt no_unset pipe_fail extendedglob

fail() { print -u2 -r -- "solution.zsh: $1"; exit 1; }
[[ $# -ge 1 ]] || fail 'usage: solution.zsh ROOT [ARGS...]'
root=$1
[[ $root == /* ]] || root="./$root"
[[ -d $root && ! -L $root ]] || fail 'ROOT must be a directory'
file="$root/monitor.toml"
[[ -f $file && ! -L $file ]] || fail 'monitor.toml must be a regular file'

# Keep physical lines and remember whether each ended in LF. read preserves CR.
 typeset -a lines endings output
while true; do
  line=''
  if IFS= read -r line; then
    lines+=("$line"); endings+=(1)
  else
    [[ -n $line ]] || break
    lines+=("$line"); endings+=(0)
    break
  fi
done < "$file" || fail 'cannot read monitor.toml'

# Strip TOML comments while respecting quoted strings; comments are not stored.
strip_comment() {
  local text=$1 quote='' escaped=0 c i
  for (( i=1; i<=${#text}; i++ )); do
    c=${text[i]}
    if (( escaped )); then escaped=0; continue; fi
    if [[ $quote == '"' && $c == $'\\' ]]; then escaped=1; continue; fi
    if [[ -n $quote ]]; then
      [[ $c == $quote ]] && quote=''
      continue
    fi
    if [[ $c == '"' || $c == "'" ]]; then quote=$c; continue; fi
    if [[ $c == '#' ]]; then
      REPLY=${text[1,$((i-1))]}
      return 0
    fi
  done
  REPLY=$text
}

# A conservative validator for TOML values commonly used in configuration files.
# Scalars follow TOML's boolean/string/numeric/date forms; collections are checked
# for balanced delimiters, quoting, and separator errors.
valid_value() {
  local v=$1 n=${#1} c quote='' escaped=0 depth=0 prev='' first=0 last_nonspace=0 i
  [[ -n $v ]] || return 1
  [[ $v == true || $v == false ]] && return 0
  # Basic/literal single-line strings.
  if [[ ${v[1]} == '"' || ${v[1]} == "'" ]]; then
    [[ $n -ge 2 && ${v[-1]} == ${v[1]} ]] || return 1
    if [[ ${v[1]} == '"' ]]; then
      # Reject unescaped quotes and invalid bare backslashes/control bytes.
      for (( i=2; i<n; i++ )); do
        c=${v[i]}
        if (( escaped )); then
          [[ $c == 'b' || $c == 't' || $c == 'n' || $c == 'f' || $c == 'r' || $c == '"' || $c == $'\\' || $c == 'u' || $c == 'U' ]] || return 1
          escaped=0; continue
        fi
        if [[ $c == $'\\' ]]; then escaped=1; continue; fi
        [[ $c != '"' ]] || return 1
      done
      (( escaped == 0 )) || return 1
    else
      for (( i=2; i<n; i++ )); do [[ ${v[i]} != "'" ]] || return 1; done
    fi
    return 0
  fi
  # TOML numeric literals (including special floats and RFC3339-like dates).
  [[ $v =~ '^[+-]?(inf|nan)$' || $v =~ '^[+-]?((0|[1-9]([0-9]|_[0-9])*)(\.[0-9]([0-9]|_[0-9])*)?([eE][+-]?[0-9]([0-9]|_[0-9])*)?|0x[0-9A-Fa-f]([0-9A-Fa-f]|_[0-9A-Fa-f])*|0o[0-7]([0-7]|_[0-7])*|0b[01]([01]|_[01])*)$' ]] && return 0
  [[ $v =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}([Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?([Zz]|[+-][0-9]{2}:[0-9]{2})?)?$' || $v =~ '^[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?$' ]] && return 0
  # Arrays and inline tables. Split at top-level commas and recursively validate
  # each value, preserving the source text for the eventual byte-only edit.
  if [[ ${v[1]} == '[' && ${v[-1]} == ']' ]] || [[ ${v[1]} == '{' && ${v[-1]} == '}' ]]; then
    local open=${v[1]} close=${v[-1]} piece start=2 item empty=1 inline=0
    local -a closers
    [[ $open == '{' ]] && inline=1
    closers=($close)
    quote=''; escaped=0; first=2
    for (( i=2; i<n; i++ )); do
      c=${v[i]}
      if (( escaped )); then escaped=0; continue; fi
      if [[ $quote == '"' && $c == $'\\' ]]; then escaped=1; continue; fi
      if [[ -n $quote ]]; then [[ $c == $quote ]] && quote=''; continue; fi
      if [[ $c == '"' || $c == "'" ]]; then quote=$c; continue; fi
      if [[ $c == '[' ]]; then closers+=(']'); continue; fi
      if [[ $c == '{' ]]; then closers+=( '}'); continue; fi
      if [[ $c == ']' || $c == '}' ]]; then
        [[ $c == ${closers[-1]} && ${#closers} -gt 1 ]] || return 1
        closers[-1]=(); continue
      fi
      if [[ $c == ',' && ${#closers} == 1 ]]; then
        piece=${v[$first,$((i-1))]}
        piece=${piece##[[:space:]]#}; piece=${piece%%[[:space:]]#}
        [[ -n $piece ]] || return 1
        if (( inline )); then
          [[ $piece =~ '^[A-Za-z0-9_-]+[[:space:]]*=[[:space:]]*(.+)$' ]] || return 1
          item=${match[1]}; item=${item##[[:space:]]#}; item=${item%%[[:space:]]#}
          valid_value "$item" || return 1
        else
          valid_value "$piece" || return 1
        fi
        empty=0; first=$((i+1)); continue
      fi
    done
    [[ -z $quote && ${#closers} == 1 && ${closers[1]} == $close ]] || return 1
    piece=${v[$first,$((n-1))]}
    piece=${piece##[[:space:]]#}; piece=${piece%%[[:space:]]#}
    if [[ -n $piece ]]; then
      if (( inline )); then
        [[ $piece =~ '^[A-Za-z0-9_-]+[[:space:]]*=[[:space:]]*(.+)$' ]] || return 1
        item=${match[1]}; item=${item##[[:space:]]#}; item=${item%%[[:space:]]#}
        valid_value "$item" || return 1
      else
        valid_value "$piece" || return 1
      fi
    elif (( inline && ! empty )); then
      return 1
    fi
    return 0
  fi
  return 1
}

# Parse every nonblank statement and locate the single semantic target.
typeset -A seen tables
typeset -a section
section=()
target_count=0
target_line=0
target_start=0
target_end=0
target_value=''
for (( li=1; li<=${#lines}; li++ )); do
  raw=${lines[li]}
  parse=$raw
  [[ $parse == *$'\r' ]] && parse=${parse[1,$(( ${#parse}-1 ))]}
  strip_comment "$parse"; stmt=$REPLY
  # TOML has no effect from whitespace-only lines.
  stmt=${stmt##[[:space:]]#}; stmt=${stmt%%[[:space:]]#}
  [[ -n $stmt ]] || continue
  if [[ $stmt == \[* ]]; then
    [[ $stmt =~ '^\[([A-Za-z0-9_-]+([[:space:]]*\.[[:space:]]*[A-Za-z0-9_-]+)*)\]$' ]] || fail "malformed table header at line $li"
    keypath=${match[1]//[[:space:]]/}
    [[ -z ${tables[$keypath]-} ]] || fail "duplicate table at line $li"
    tables[$keypath]=1
    section=(${(s:.:)keypath})
    continue
  fi
  [[ $stmt =~ '^([A-Za-z0-9_-]+([[:space:]]*\.[[:space:]]*[A-Za-z0-9_-]+)*)[[:space:]]*=[[:space:]]*(.*)$' ]] || fail "malformed assignment at line $li"
  keypath=${match[1]//[[:space:]]/}
  value=${match[3]}
  value=${value##[[:space:]]#}; value=${value%%[[:space:]]#}
  [[ -n $value ]] || fail "missing value at line $li"
  fullpath="${(j:.:)section}"
  [[ -z $fullpath ]] || fullpath="$fullpath."
  fullpath="$fullpath$keypath"
  [[ -z ${seen[$fullpath]-} ]] || fail "duplicate key at line $li"
  seen[$fullpath]=1
  valid_value "$value" || fail "malformed TOML value at line $li"
  if [[ $fullpath == delivery.alerts.enabled ]]; then
    (( target_count++ ))
    target_line=$li
    target_value=$value
    # Find the original value's exact token bounds (only bool is changeable).
    [[ $value == true || $value == false ]] || fail 'delivery.alerts.enabled must be a boolean'
    local_prefix=${match[0]-}
    # The key/value match spans the commentless statement; locate value text by length.
    vlen=${#value}
    # Trimming above removes only surrounding whitespace. Search the raw line from '='.
    eqpos=0
    for (( j=1; j<=${#parse}; j++ )); do [[ ${parse[j]} == '=' ]] && { eqpos=$j; break; }; done
    (( eqpos > 0 )) || fail "malformed assignment at line $li"
    tailpart=${parse[$((eqpos+1)),-1]}
    offset=1
    while (( offset <= ${#tailpart} )) && [[ ${tailpart[offset]} == ' ' || ${tailpart[offset]} == $'\t' ]]; do (( offset++ )); done
    target_start=$((eqpos+offset))
    target_end=$((target_start+vlen-1))
  fi
done
(( target_count == 1 )) || fail 'delivery.alerts.enabled is missing or ambiguous'
[[ $target_value == false ]] || fail 'delivery.alerts.enabled is already true'

# Prepare a sibling temporary file only after all input validation succeeds.
# cp -p retains mode; replacing the original is a single same-volume rename.
tmp=$(mktemp "$root/.monitor.toml.XXXXXXXX") || fail 'cannot create temporary file'
cleanup() { [[ -n ${tmp-} && -e $tmp ]] && rm -f -- "$tmp"; }
trap cleanup EXIT
trap 'cleanup; exit 1' HUP INT TERM
cp -p -- "$file" "$tmp" || fail 'cannot preserve monitor.toml metadata'
: > "$tmp" || fail 'cannot write temporary file'
for (( li=1; li<=${#lines}; li++ )); do
  out=${lines[li]}
  if (( li == target_line )); then
    out="${out[1,$((target_start-1))]}true${out[$((target_end+1)),-1]}"
  fi
  if (( endings[li] )); then printf '%s\n' "$out" >> "$tmp" || fail 'write failed'
  else printf '%s' "$out" >> "$tmp" || fail 'write failed'
  fi
done
mv -f -- "$tmp" "$file" || fail 'cannot replace monitor.toml'
tmp=''
exit 0
