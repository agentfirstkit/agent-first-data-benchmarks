#!/bin/zsh -f
emulate -LR zsh
setopt NO_UNSET PIPE_FAIL

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# != 1 )); then
  fail 'usage: solution.zsh ROOT'
fi
root=$1
if [[ ! -d "$root" || -L "$root" ]]; then
  fail 'ROOT must be a directory and not a symbolic link'
fi
file="$root/build.yaml"
if [[ ! -f "$file" || -L "$file" ]]; then
  fail 'ROOT/build.yaml must be a regular file and not a symbolic link'
fi

# Parse the complete document, then independently require the precise typed value.
yaml_doc=$(afdata read "$file" --raw --require-type object 2>/dev/null)
rc=$?
if (( rc != 0 )) || [[ -z "$yaml_doc" ]]; then
  fail 'build.yaml is not a valid YAML mapping'
fi
old_value=$(afdata read "$file" /jobs/test/strategy/matrix/retry --raw --require-type integer 2>/dev/null)
rc=$?
if (( rc != 0 )) || [[ "$old_value" != 2 ]]; then
  fail 'jobs.test.strategy.matrix.retry must be integer 2'
fi

# Check the restricted block-mapping form while retaining each original line and
# its exact line ending. afdata above provides the YAML syntax/type validation.
typeset -a saved_lines saved_terms saved_crs
saved_lines=()
saved_terms=()
saved_crs=()
typeset -a node_indents node_keys node_children
node_indents=()
node_keys=()
node_children=()
typeset -A seen_keys
seen_keys=()
target_count=0
target_index=0
line_number=0

while true; do
  line=''
  if IFS= read -r line; then
    had_lf=1
  else
    had_lf=0
    [[ -n "$line" ]] || break
  fi
  (( line_number += 1 ))
  raw_line=$line
  had_cr=0
  if (( had_lf )) && [[ "$line" == *$'\r' ]]; then
    had_cr=1
    line=${line%$'\r'}
  elif [[ "$line" == *$'\r'* ]]; then
    fail "invalid carriage return on line $line_number"
  fi
  saved_lines+=("$raw_line")
  saved_terms+=("$had_lf")
  saved_crs+=("$had_cr")

  if [[ "$line" == *$'\t'* ]]; then
    fail "tabs are not allowed in YAML indentation or values (line $line_number)"
  fi
  if [[ "$line" =~ '^[ ]*(#.*)?$' ]]; then
    continue
  fi
  if [[ ! "$line" =~ '^([ ]*)([A-Za-z_][A-Za-z0-9_.-]*):([ ]+|$)(.*)$' ]]; then
    fail "unsupported YAML block-mapping line $line_number"
  fi
  indent=${#match[1]}
  key=${match[2]}
  value_prefix=${match[3]}
  value=${match[4]}
  value_empty=0
  if [[ -z "$value" || "$value" == \#* ]]; then
    value_empty=1
  fi
  if (( indent == 0 )) && (( ${#node_indents[@]} > 0 )); then
    node_indents=()
    node_keys=()
    node_children=()
  fi
  while (( ${#node_indents[@]} > 0 && indent <= node_indents[-1] )); do
    node_indents[-1]=()
    node_keys[-1]=()
    node_children[-1]=()
  done
  if (( ${#node_indents[@]} > 0 )); then
    if (( node_children[-1] == 0 )); then
      fail "unexpected indentation on line $line_number"
    fi
  elif (( indent != 0 )); then
    fail "top-level YAML mapping must start in column one (line $line_number)"
  fi

  scope=''
  for active_key in "${node_keys[@]}"; do
    scope+="${active_key}/"
  done
  duplicate_id="$scope$key"
  if (( ${+seen_keys[$duplicate_id]} )); then
    fail "duplicate YAML key on line $line_number"
  fi
  seen_keys[$duplicate_id]=1

  # Only scalar values and nested block mappings are in the accepted subset.
  if (( ! value_empty )); then
    if [[ "$value" =~ '^[&*!{|>\[]' ]]; then
      fail "anchors, aliases, tags, collections and multiline scalars are not allowed (line $line_number)"
    fi
    if [[ "$value" =~ '^[|>]( |$|#)' ]]; then
      fail "multiline scalars are not allowed (line $line_number)"
    fi
  fi
  node_indents+=("$indent")
  node_keys+=("$key")
  if (( value_empty )); then
    node_children+=(1)
  else
    node_children+=(0)
  fi

  full_path=''
  for active_key in "${node_keys[@]}"; do
    if [[ -n "$full_path" ]]; then full_path+='/'; fi
    full_path+="$active_key"
  done
  if [[ "$full_path" == 'jobs/test/strategy/matrix/retry' ]]; then
    (( target_count += 1 ))
    target_index=${#saved_lines[@]}
    if [[ ! "$value" =~ '^2([ ]*(#.*)?)$' ]]; then
      fail 'retry must be written as the integer scalar 2, optionally followed by a comment'
    fi
  fi
done < "$file"

if (( target_count != 1 )); then
  fail 'the target retry mapping must occur exactly once'
fi

# Stage the byte-preserving single-token replacement beside the input.
tmp=$(mktemp "$root/.build.yaml.XXXXXXXX")
rc=$?
if (( rc != 0 )) || [[ -z "$tmp" ]]; then
  fail 'could not create a staging file inside ROOT'
fi
cleanup() {
  if [[ -n ${tmp:-} && -e "$tmp" ]]; then
    afdata file remove "$tmp" >/dev/null 2>&1
    cleanup_rc=$?
    if (( cleanup_rc != 0 )); then
      rm -f -- "$tmp" 2>/dev/null
    fi
  fi
}
trap cleanup EXIT

index=1
for output_line in "${saved_lines[@]}"; do
  if (( saved_crs[index] )); then output_line=${output_line%$'\r'}; fi
  if (( index == target_index )); then
    # Keep everything through the value's leading spaces, and its comment suffix.
    if [[ "$output_line" =~ '^([ ]*retry:[ ]*)2([ ]*(#.*)?)$' ]]; then
      output_line="${match[1]}3${match[2]}"
    else
      fail 'could not safely stage the retry scalar replacement'
    fi
  fi
  if (( saved_crs[index] )); then output_line+=$'\r'; fi
  if print -rn -- "$output_line" >> "$tmp"; then
    :
  else
    fail 'could not write the staging file'
  fi
  if (( saved_terms[index] )); then
    if print -rn -- $'\n' >> "$tmp"; then :; else fail 'could not write the staging file'; fi
  fi
  (( index += 1 ))
done

staged_doc=$(afdata read "$tmp" --input-format yaml --raw --require-type object 2>/dev/null)
rc=$?
if (( rc != 0 )) || [[ -z "$staged_doc" ]]; then
  fail 'staged YAML failed validation'
fi
new_value=$(afdata read "$tmp" /jobs/test/strategy/matrix/retry --input-format yaml --raw --require-type integer 2>/dev/null)
rc=$?
if (( rc != 0 )) || [[ "$new_value" != 3 ]]; then
  fail 'staged retry value failed typed validation'
fi

# afdata atomically renames the staged file over the target and keeps permissions.
afdata file rename "$tmp" "$file" --replace >/dev/null 2>&1
rc=$?
if (( rc != 0 )); then
  fail 'could not install the validated YAML update'
fi
tmp=''
trap - EXIT HUP INT TERM
exit 0
