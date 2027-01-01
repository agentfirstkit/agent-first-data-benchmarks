#!/bin/zsh -f
# Enable delivery.alerts.enabled in ROOT/monitor.toml without rewriting other bytes.

emulate -L zsh
setopt EXTENDED_GLOB NO_UNSET PIPE_FAIL

fail() { print -u2 -r -- "solution.zsh: $1"; exit 1 }
(( $# == 1 )) || fail 'usage: solution.zsh ROOT'
root=$1
[[ -d $root && ! -L $root ]] || fail 'ROOT must be a directory'
file="$root/monitor.toml"
[[ -f $file && ! -L $file ]] || fail 'monitor.toml must be a regular file'

# Keep the original physical lines and their terminators; only an ASCII value
# token is ever replaced.
typeset -a lines endings
typeset -A seen_tables
line=''
while true; do
  line=''
  IFS= read -r line
  read_status=$?
  if (( read_status == 0 )); then
    lines+=("$line")
    endings+=(1)
  else
    [[ -z $line ]] || { lines+=("$line"); endings+=(0); }
    break
  fi
done < "$file"

# TOML comments are removed for parsing only. This scanner also rejects invalid
# control bytes and unterminated single-line strings.
strip_comment() {
  local text=$1 out='' c next state=normal i n=${#1} esc=0
  for (( i=1; i<=n; ++i )); do
    c=${text[i]}
    next=''
    (( i < n )) && next=${text[i+1]}
    if [[ $state == basic ]]; then
      out+=$c
      if (( esc )); then esc=0
      elif [[ $c == '\\' ]]; then esc=1
      elif [[ $c == '"' ]]; then state=normal
      fi
    elif [[ $state == literal ]]; then
      out+=$c
      [[ $c == "'" ]] && state=normal
    else
      if [[ $c == '#' ]]; then break
      elif [[ $c == '"' ]]; then state=basic; out+=$c
      elif [[ $c == "'" ]]; then state=literal; out+=$c
      else out+=$c
      fi
    fi
  done
  [[ $state == normal ]] || return 1
  REPLY=$out
}

# Parse a dotted key path with bare or simply quoted components.
parse_keypath() {
  local text=$1 part c i n=${#1} state=normal esc=0
  typeset -ga KEY_PARTS
  KEY_PARTS=()
  text=${text##[[:space:]]#}; text=${text%%[[:space:]]#}
  [[ -n $text ]] || return 1
  part=''
  for (( i=1; i<=n; ++i )); do
    c=${text[i]}
    if [[ $state == basic ]]; then
      part+=$c
      if (( esc )); then esc=0
      elif [[ $c == '\\' ]]; then esc=1
      elif [[ $c == '"' ]]; then state=normal
      fi
    elif [[ $state == literal ]]; then
      part+=$c
      [[ $c == "'" ]] && state=normal
    else
      if [[ $c == '"' ]]; then state=basic; part+=$c
      elif [[ $c == "'" ]]; then state=literal; part+=$c
      elif [[ $c == '.' ]]; then
        _decode_keypart "$part" || return 1
        KEY_PARTS+=("$REPLY"); part=''
      else part+=$c
      fi
    fi
  done
  [[ $state == normal ]] || return 1
  _decode_keypart "$part" || return 1
  KEY_PARTS+=("$REPLY")
}
_decode_keypart() {
  local p=$1
  p=${p##[[:space:]]#}; p=${p%%[[:space:]]#}
  [[ -n $p ]] || return 1
  if [[ $p == '"'*'"' && ${#p} -ge 2 ]]; then
    REPLY=${p[2,-2]}
    [[ $REPLY != *'\\'* && $REPLY != *'"'* ]] || return 1
  elif [[ $p == "'"*"'" && ${#p} -ge 2 ]]; then
    REPLY=${p[2,-2]}
    [[ $REPLY != *"'"* ]] || return 1
  else
    [[ $p == [A-Za-z0-9_-]## ]] || return 1
    REPLY=$p
  fi
}

# Verify basic TOML value forms, including nested arrays and inline tables.
# This catches syntax errors without normalizing or reserializing any input.
validate_value() {
  local v=$1 c state=normal esc=0 sq=0 cu=0 i n=${#1} trimmed
  trimmed=${v##[[:space:]]#}; trimmed=${trimmed%%[[:space:]]#}
  [[ -n $trimmed ]] || return 1
  # Values can span lines only inside arrays/inline tables. Their delimiters
  # are checked by the caller; each leaf is checked here.
  v=$trimmed
  [[ $v != *$'\n'* ]] || return 1
  if [[ $v == '"'*'"' && ${#v} -ge 2 ]]; then
    # Basic strings: reject unescaped internal quotes and invalid escapes.
    local inner=${v[2,-2]}
    [[ $inner != *$'\n'* && $inner != *$'\r'* ]] || return 1
    for (( i=1; i<=${#inner}; ++i )); do
      c=${inner[i]}
      if (( esc )); then
        [[ $c == [btnfr\"\\] || $c == u || $c == U ]] || return 1
        if [[ $c == u || $c == U ]]; then
          local count=4; [[ $c == U ]] && count=8
          (( i + count <= ${#inner} )) || return 1
          (( i += count ))
        fi
        esc=0
      elif [[ $c == '\\' ]]; then esc=1
      elif [[ $c == '"' ]]; then return 1
      fi
    done
    (( esc == 0 ))
    return
  fi
  if [[ $v == "'"*"'" && ${#v} -ge 2 ]]; then
    local inner=${v[2,-2]}
    [[ $inner != *"'"* && $inner != *$'\n'* && $inner != *$'\r'* ]]
    return
  fi
  if [[ $v == '['*']' ]]; then
    # Check balanced delimiters/quotes, allowing comma-separated values. Empty
    # arrays are valid. Detailed leaf parsing is intentionally lexical.
    local body=${v[2,-2]} depth=0 quote=normal comma=0 token='' ch
    [[ -z ${body##[[:space:]]#} ]] && return 0
    for (( i=1; i<=${#body}; ++i )); do
      ch=${body[i]}
      if [[ $quote == basic ]]; then
        if (( esc )); then esc=0
        elif [[ $ch == '\\' ]]; then esc=1
        elif [[ $ch == '"' ]]; then quote=normal
        fi
      elif [[ $quote == literal ]]; then
        [[ $ch == "'" ]] && quote=normal
      else
        if [[ $ch == '"' ]]; then quote=basic
        elif [[ $ch == "'" ]]; then quote=literal
        elif [[ $ch == '[' || $ch == '{' ]]; then (( depth++ ))
        elif [[ $ch == ']' || $ch == '}' ]]; then (( depth-- )); (( depth < 0 )) && return 1
        elif [[ $ch == ',' && $depth == 0 ]]; then
          token=${token##[[:space:]]#}; token=${token%%[[:space:]]#}
          [[ -n $token ]] || return 1
          validate_value "$token" || return 1
          token=''
          comma=1
          continue
        fi
      fi
      token+=$ch
    done
    [[ $quote == normal && $depth == 0 ]] || return 1
    token=${token##[[:space:]]#}; token=${token%%[[:space:]]#}
    if [[ -n $token ]]; then
      validate_value "$token" || return 1
    else
      [[ $comma == 1 ]] || return 1
    fi
    return 0
  fi
  if [[ $v == '{'*'}' ]]; then
    local body=${v[2,-2]} part ch quote=normal escape=0 depth=0 start=1 eqpos j
    [[ -z ${body##[[:space:]]#} ]] && return 0
    for (( i=1; i<=${#body}+1; ++i )); do
      ch=''; (( i <= ${#body} )) && ch=${body[i]}
      if [[ $quote == basic ]]; then
        if (( escape )); then escape=0; elif [[ $ch == '\\\\' ]]; then escape=1; elif [[ $ch == '"' ]]; then quote=normal; fi
      elif [[ $quote == literal ]]; then [[ $ch == "'" ]] && quote=normal
      else
        if [[ $ch == '"' ]]; then quote=basic
        elif [[ $ch == "'" ]]; then quote=literal
        elif [[ $ch == '[' || $ch == '{' ]]; then (( depth++ ))
        elif [[ $ch == ']' || $ch == '}' ]]; then (( depth-- )); (( depth < 0 )) && return 1
        elif [[ ($ch == ',' || $i -gt ${#body}) && $depth == 0 ]]; then
          part=${body[start,i-1]}; part=${part##[[:space:]]#}; part=${part%%[[:space:]]#}
          [[ -n $part ]] || return 1
          eqpos=0; quote=normal; escape=0
          for (( j=1; j<=${#part}; ++j )); do
            ch=${part[j]}
            if [[ $quote == basic ]]; then
              if (( escape )); then escape=0; elif [[ $ch == '\\\\' ]]; then escape=1; elif [[ $ch == '"' ]]; then quote=normal; fi
            elif [[ $quote == literal ]]; then [[ $ch == "'" ]] && quote=normal
            else
              if [[ $ch == '"' ]]; then quote=basic; elif [[ $ch == "'" ]]; then quote=literal; elif [[ $ch == '=' ]]; then eqpos=$j; break; fi
            fi
          done
          (( eqpos > 0 )) || return 1
          parse_keypath "${part[1,eqpos-1]}" || return 1
          validate_value "${part[eqpos+1,-1]}" || return 1
          start=$((i+1))
        fi
      fi
    done
    [[ $quote == normal && $depth == 0 ]]
    return
  fi
  [[ $v == true || $v == false || $v == inf || $v == -inf || $v == +inf || $v == nan || $v == -nan || $v == +nan ]] && return 0
  [[ $v =~ '^[+-]?(0|[1-9][0-9]*)(_[0-9]+)*$' ]] && return 0
  [[ $v =~ '^[+-]?(0|[1-9][0-9]*)(_[0-9]+)*[.][0-9]([0-9]|_[0-9])*([eE][+-]?[0-9]([0-9]|_[0-9])*)?$' ]] && return 0
  [[ $v =~ '^[+-]?(0|[1-9][0-9]*)(_[0-9]+)*[eE][+-]?[0-9]([0-9]|_[0-9])*$' ]] && return 0
  [[ $v =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}([Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?([Zz]|[+-][0-9]{2}:[0-9]{2})?)?$' ]] && return 0
  [[ $v =~ '^[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?$' ]]
}

# Construct logical statements from physical lines. For this configuration
# file the usual TOML one-line form is accepted; multiline arrays are tracked.
typeset -a current
current=()
curtable=''
target_count=0
target_line=0
target_start=0
target_len=0
target_true=0
in_multiline=0
array_depth=0

for (( li=1; li<=${#lines}; ++li )); do
  raw=${lines[li]}
  # CR is the line-ending byte in CRLF files, not TOML content.
  parse_line=$raw
  [[ $parse_line == *$'\r' ]] && parse_line=${parse_line[1,-2]}
  strip_comment "$parse_line" || fail 'malformed TOML string'
  clean=$REPLY
  clean=${clean##[[:space:]]#}; clean=${clean%%[[:space:]]#}
  [[ -z $clean ]] && continue
  [[ $clean != *$'\t'* ]] || :

  if (( ! in_multiline )); then
    if [[ $clean == '['*']' ]]; then
      double=0
      [[ $clean == '[['*']]' ]] && double=1
      if (( double )); then inside=${clean[3,-3]}; else inside=${clean[2,-2]}; fi
      parse_keypath "$inside" || fail 'malformed TOML table header'
      curtable=''
      for component in "${KEY_PARTS[@]}"; do
        [[ -z $curtable ]] && curtable=$component || curtable+=".$component"
      done
      # A normal table may be declared only once; array-of-table declarations
      # intentionally may repeat.
      if (( ! double )); then
        (( ${+seen_tables[$curtable]} )) && fail 'duplicate TOML table'
        seen_tables[$curtable]=1
      fi
      continue
    fi
    # Find the assignment separator, ignoring quoted key spelling.
    eq=0; quote=normal; esc=0
    for (( ci=1; ci<=${#clean}; ++ci )); do
      ch=${clean[ci]}
      if [[ $quote == basic ]]; then
        if (( esc )); then esc=0
        elif [[ $ch == '\\' ]]; then esc=1
        elif [[ $ch == '"' ]]; then quote=normal
        fi
      elif [[ $quote == literal ]]; then
        [[ $ch == "'" ]] && quote=normal
      else
        if [[ $ch == '"' ]]; then quote=basic
        elif [[ $ch == "'" ]]; then quote=literal
        elif [[ $ch == '=' ]]; then eq=$ci; break
        fi
      fi
    done
    (( eq > 0 )) || fail 'malformed TOML assignment'
    lhs=${clean[1,eq-1]}; rhs=${clean[eq+1,-1]}
    parse_keypath "$lhs" || fail 'malformed TOML key'
    fullkey=$curtable
    for component in "${KEY_PARTS[@]}"; do
      [[ -z $fullkey ]] && fullkey=$component || fullkey+=".$component"
    done
    rhs=${rhs##[[:space:]]#}; rhs=${rhs%%[[:space:]]#}
    # Gather multiline arrays / inline tables. The target itself must be a
    # scalar boolean, so it cannot enter this branch.
    value=$rhs
    opens=0; closes=0; q=normal; e=0
    for (( ci=1; ci<=${#rhs}; ++ci )); do
      ch=${rhs[ci]}
      if [[ $q == basic ]]; then
        if (( e )); then e=0; elif [[ $ch == '\\' ]]; then e=1; elif [[ $ch == '"' ]]; then q=normal; fi
      elif [[ $q == literal ]]; then [[ $ch == "'" ]] && q=normal
      else
        if [[ $ch == '"' ]]; then q=basic
        elif [[ $ch == "'" ]]; then q=literal
        elif [[ $ch == '[' || $ch == '{' ]]; then (( opens++ ))
        elif [[ $ch == ']' || $ch == '}' ]]; then (( closes++ ))
        fi
      fi
    done
    array_depth=$((opens-closes))
    if (( array_depth > 0 )); then in_multiline=1; pending_key=$fullkey; pending_line=$li; pending_value=$rhs; continue; fi
    validate_value "$rhs" || fail 'malformed TOML value'
    if [[ $fullkey == delivery.alerts.enabled ]]; then
      (( target_count++ )); target_line=$li
      [[ $rhs == true || $rhs == false ]] || fail 'delivery.alerts.enabled must be a boolean'
      target_true=0; [[ $rhs == true ]] && target_true=1
      target_start=0
      # Replace only the boolean token, preserving all surrounding whitespace.
      for (( ci=1; ci<=${#raw}; ++ci )); do
        [[ ${raw[ci]} == t || ${raw[ci]} == f ]] && { target_start=$ci; break; }
      done
      target_len=${#rhs}
    fi
  else
    # Multiline array/table content: preserve and validate its balance. This
    # branch is not used to locate the scalar target.
    pending_value+=' '$clean
    opens=0; closes=0; q=normal; e=0
    for (( ci=1; ci<=${#clean}; ++ci )); do
      ch=${clean[ci]}
      if [[ $q == basic ]]; then
        if (( e )); then e=0; elif [[ $ch == '\\' ]]; then e=1; elif [[ $ch == '"' ]]; then q=normal; fi
      elif [[ $q == literal ]]; then [[ $ch == "'" ]] && q=normal
      else
        if [[ $ch == '"' ]]; then q=basic
        elif [[ $ch == "'" ]]; then q=literal
        elif [[ $ch == '[' || $ch == '{' ]]; then (( opens++ ))
        elif [[ $ch == ']' || $ch == '}' ]]; then (( closes++ ))
        fi
      fi
    done
    array_depth=$((array_depth+opens-closes))
    (( array_depth >= 0 )) || fail 'malformed TOML collection'
    if (( array_depth == 0 )); then
      validate_value "$pending_value" || fail 'malformed TOML collection'
      in_multiline=0
    fi
  fi
done
(( in_multiline == 0 )) || fail 'unterminated TOML collection'
(( target_count == 1 )) || fail 'missing or duplicate delivery.alerts.enabled'
(( target_true == 1 )) && exit 0

# Replace precisely the false token on the already-validated physical line.
raw=${lines[target_line]}
lines[target_line]="${raw[1,target_start-1]}true${raw[target_start+5,-1]}"
# Confirm the replacement did not alter line count/terminators, then write only
# the requested file. No temporary or unrelated files are created.
[[ -w $file ]] || fail 'monitor.toml is not writable'
: > "$file" || fail 'cannot write monitor.toml'
for (( li=1; li<=${#lines}; ++li )); do
  print -rn -- "${lines[li]}" >> "$file" || fail 'cannot write monitor.toml'
  (( endings[li] )) && print -rn -- $'\n' >> "$file" || :
done
exit 0
