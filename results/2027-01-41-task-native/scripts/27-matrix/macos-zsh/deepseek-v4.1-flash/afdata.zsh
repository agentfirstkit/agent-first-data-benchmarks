#!/bin/zsh -f

emulate -L zsh

# Reject an invocation without exactly one ROOT argument.
if (( $# != 1 )); then
  exit 2
fi

root=$1
if [[ -z $root ]]; then
  exit 2
fi

# Normalize trailing slashes without resolving or changing the path itself.
while [[ $root == */ && $root != / ]]; do
  root=${root%/}
done
if [[ -z $root ]]; then
  root=/
fi

# The root must be a real directory and the input a regular file in it.
if [[ ! -d $root || -L $root ]]; then
  exit 1
fi
file="${root%/}/build.yaml"
if [[ ! -f $file || -L $file ]]; then
  exit 1
fi

# Confirm through afdata that build.yaml is a regular file directly in ROOT.
listing=$(afdata file list "$root" --name build.yaml --relative --require-count 1 --raw) || exit 1
if [[ $listing != '["build.yaml"]' ]]; then
  exit 1
fi

# Parse the YAML and require the existing value to be integer 2 (not "2" or 2.0).
value=$(afdata read "$file" /jobs/test/strategy/matrix/retry --require-type integer --raw) || exit 1
if [[ $value != 2 ]]; then
  exit 1
fi

# Return success if a quoted scalar closes on the same line and has only an
# optional comment after it.  An unclosed quote would be a multiline scalar.
scan_quoted() {
  local s=$1 q=$2
  local -i i=2 len=${#s}
  local c next
  while (( i <= len )); do
    c=${s[i]}
    if [[ $q == '"' && $c == '\' ]]; then
      (( i += 2 ))
      continue
    fi
    if [[ $c == $q ]]; then
      if [[ $q == "'" && i -lt len ]]; then
        next=${s[i+1]}
        if [[ $next == "'" ]]; then
          (( i += 2 ))
          continue
        fi
      fi
      (( i += 1 ))
      while (( i <= len )); do
        c=${s[i]}
        if [[ $c == ' ' || $c == $'\t' ]]; then
          (( i += 1 ))
          continue
        fi
        if [[ $c == '#' ]]; then
          return 0
        fi
        return 1
      done
      return 0
    fi
    (( i += 1 ))
  done
  return 1
}

# Validate a flow collection that begins and ends on this line.  Aliases and
# anchors at the start of a flow node are rejected, as are multiline flows.
scan_flow() {
  local s=$1
  local stack=""
  local -i i=1 len=${#s}
  local -i at_start=1 closed=0
  local c q top
  while (( i <= len )); do
    c=${s[i]}
    if [[ $c == '[' || $c == '{' ]]; then
      if [[ $c == '[' ]]; then
        stack="${stack}]"
      else
        stack="${stack}}"
      fi
      (( i += 1 ))
      at_start=1
      continue
    fi
    if [[ $c == ']' || $c == '}' ]]; then
      if [[ -z $stack ]]; then
        return 1
      fi
      top=${stack[-1]}
      if [[ $c != $top ]]; then
        return 1
      fi
      if (( ${#stack} == 1 )); then
        stack=""
      else
        stack=${stack[1,-2]}
      fi
      (( i += 1 ))
      if [[ -z $stack ]]; then
        while (( i <= len )); do
          c=${s[i]}
          if [[ $c == ' ' || $c == $'\t' ]]; then
            (( i += 1 ))
            continue
          fi
          if [[ $c == '#' ]]; then
            return 0
          fi
          return 1
        done
        return 0
      fi
      at_start=0
      continue
    fi
    if [[ $c == '#' ]]; then
      if (( i == 1 )) || [[ ${s[i-1]} == ' ' || ${s[i-1]} == $'\t' ]]; then
        # A comment before the collection closes would leave it multiline.
        return 1
      fi
      at_start=0
      (( i += 1 ))
      continue
    fi
    if [[ $c == "'" || $c == '"' ]]; then
      if (( at_start )); then
        q=$c
        (( i += 1 ))
        closed=0
        while (( i <= len )); do
          c=${s[i]}
          if [[ $q == '"' && $c == '\' ]]; then
            (( i += 2 ))
            continue
          fi
          if [[ $c == $q ]]; then
            if [[ $q == "'" && i -lt len && ${s[i+1]} == "'" ]]; then
              (( i += 2 ))
              continue
            fi
            (( i += 1 ))
            closed=1
            break
          fi
          (( i += 1 ))
        done
        if (( ! closed )); then
          return 1
        fi
        at_start=0
        continue
      fi
      at_start=0
      (( i += 1 ))
      continue
    fi
    if [[ $c == ',' ]]; then
      at_start=1
      (( i += 1 ))
      continue
    fi
    if [[ $c == ':' ]]; then
      at_start=1
      (( i += 1 ))
      continue
    fi
    if [[ $c == ' ' || $c == $'\t' ]]; then
      (( i += 1 ))
      continue
    fi
    if (( at_start )) && [[ $c == '&' || $c == '*' ]]; then
      return 1
    fi
    if (( at_start )) && [[ $c == '|' || $c == '>' ]]; then
      return 1
    fi
    at_start=0
    (( i += 1 ))
  done
  return 1
}

# Validate the scalar/node text following a mapping colon or sequence dash.
scan_value() {
  local s=$1
  local -i i=1 len=${#s}
  local c v
  while (( i <= len )); do
    c=${s[i]}
    if [[ $c == ' ' || $c == $'\t' ]]; then
      (( i += 1 ))
    else
      break
    fi
  done
  if (( i > len )); then
    return 0
  fi
  v=${s[i,-1]}
  # Skip an explicit tag token, if present, before checking the node itself.
  while [[ ${v[1]} == '!' ]]; do
    i=1
    len=${#v}
    while (( i <= len )) && [[ ${v[i]} != ' ' && ${v[i]} != $'\t' ]]; do
      (( i += 1 ))
    done
    while (( i <= len )) && [[ ${v[i]} == ' ' || ${v[i]} == $'\t' ]]; do
      (( i += 1 ))
    done
    if (( i > len )); then
      return 0
    fi
    v=${v[i,-1]}
  done
  c=${v[1]}
  if [[ $c == '#' ]]; then
    return 0
  fi
  if [[ $c == '|' || $c == '>' ]]; then
    return 1
  fi
  if [[ $c == "'" || $c == '"' ]]; then
    scan_quoted "$v" "$c"
    return $?
  fi
  if [[ $c == '[' || $c == '{' ]]; then
    scan_flow "$v"
    return $?
  fi
  if [[ $c == '&' || $c == '*' ]]; then
    return 1
  fi
  return 0
}

# Validate that a block line (or sequence item content) is a mapping entry or
# allowed scalar node, and that it contains no aliases or multiline scalars.
process_content() {
  local s=$1
  local -i allow_bare=$2
  local -i len=${#s} i=1 colon=0
  local c key value
  if (( len == 0 )); then
    return 0
  fi
  c=${s[1]}
  if [[ $c == '#' ]]; then
    return 0
  fi
  if [[ $s == '---' || $s == '...' ]]; then
    return 0
  fi
  # Sequence entry: validate its remainder as content (may be nested).
  if [[ $c == '-' ]] && { (( len == 1 )) || [[ ${s[2]} == ' ' || ${s[2]} == $'\t' ]]; }; then
    if (( len == 1 )); then
      return 0
    fi
    process_content "${s[3,-1]}" 1
    return $?
  fi

  # Find a block mapping colon outside a leading quoted key.
  local q=""
  while (( i <= len )); do
    c=${s[i]}
    if [[ -n $q ]]; then
      if [[ $q == '"' && $c == '\' ]]; then
        (( i += 2 ))
        continue
      fi
      if [[ $c == $q ]]; then
        if [[ $q == "'" && i -lt len && ${s[i+1]} == "'" ]]; then
          (( i += 2 ))
          continue
        fi
        q=""
      fi
      (( i += 1 ))
      continue
    fi
    if (( i == 1 )) && [[ $c == "'" || $c == '"' ]]; then
      q=$c
      (( i += 1 ))
      continue
    fi
    if [[ $c == ':' ]]; then
      if (( i == len )) || [[ ${s[i+1]} == ' ' || ${s[i+1]} == $'\t' ]]; then
        colon=$i
        break
      fi
    fi
    (( i += 1 ))
  done

  if (( colon == 0 )); then
    if (( allow_bare )); then
      scan_value "$s"
      return $?
    fi
    return 1
  fi

  key=${s[1,colon-1]}
  while [[ -n $key && ( ${key[-1]} == ' ' || ${key[-1]} == $'\t' ) ]]; do
    if (( ${#key} == 1 )); then
      key=""
    else
      key=${key[1,-2]}
    fi
  done
  if [[ -z $key ]]; then
    return 1
  fi
  c=${key[1]}
  if [[ $c == '&' || $c == '*' ]]; then
    return 1
  fi
  if [[ $c == "'" || $c == '"' ]]; then
    scan_quoted "$key" "$c" || return 1
  fi

  value=${s[colon+1,-1]}
  scan_value "$value"
  return $?
}

# Return 0 if a block mapping line has a nonempty, non-comment value.
line_has_scalar_value() {
  local s=$1
  local -i len=${#s} i=1 colon=0
  local c rest
  while (( i <= len )); do
    c=${s[i]}
    if [[ $c == ':' ]]; then
      if (( i == len )) || [[ ${s[i+1]} == ' ' || ${s[i+1]} == $'\t' ]]; then
        colon=$i
        break
      fi
    fi
    (( i += 1 ))
  done
  (( colon > 0 )) || return 1
  rest=${s[colon+1,-1]}
  while [[ -n $rest && ( ${rest[1]} == ' ' || ${rest[1]} == $'\t' ) ]]; do
    if (( ${#rest} == 1 )); then
      rest=""
    else
      rest=${rest[2,-1]}
    fi
  done
  if [[ -z $rest || ${rest[1]} == '#' ]]; then
    return 1
  fi
  return 0
}

# Scan the whole YAML file line by line, supporting LF, CRLF and a final line
# without a terminating newline, while preserving all spaces.
validate_yaml() {
  local file=$1
  local line content c
  local -i len i lineno=0 indent=0 prev_indent=0 prev_scalar=0
  while IFS= read -r line || [[ -n $line ]]; do
    (( lineno += 1 ))
    line=${line%$'\r'}
    len=${#line}
    i=1
    while (( i <= len )); do
      c=${line[i]}
      if [[ $c == $'\t' ]]; then
        return 1
      fi
      if [[ $c == ' ' ]]; then
        (( i += 1 ))
        continue
      fi
      break
    done
    if (( i > len )); then
      continue
    fi
    indent=$(( i - 1 ))
    content=${line[i,-1]}
    c=${content[1]}
    if [[ $c == '#' ]]; then
      continue
    fi
    # An indented sequence marker after a scalar mapping value would be a
    # multiline plain scalar continuation, not a sequence.
    if (( prev_scalar )) && (( indent > prev_indent )); then
      if [[ $c == '-' ]] && { (( ${#content} == 1 )) || [[ ${content[2]} == ' ' || ${content[2]} == $'\t' ]]; }; then
        return 1
      fi
    fi
    process_content "$content" 0 || return 1
    if [[ $content == '---' || $content == '...' ]]; then
      prev_scalar=0
    elif [[ $c == '-' ]] && { (( ${#content} == 1 )) || [[ ${content[2]} == ' ' || ${content[2]} == $'\t' ]]; }; then
      prev_scalar=0
    elif line_has_scalar_value "$content"; then
      prev_scalar=1
    else
      prev_scalar=0
    fi
    prev_indent=$indent
  done < "$file"
  return 0
}

validate_yaml "$file" || exit 1

# Recheck the old integer value and type during the atomic scalar replacement.
afdata set "$file" /jobs/test/strategy/matrix/retry \
  --expect /jobs/test/strategy/matrix/retry --equals-json 2 \
  --require-source-type integer \
  --json 3 >/dev/null || exit 1

exit 0
