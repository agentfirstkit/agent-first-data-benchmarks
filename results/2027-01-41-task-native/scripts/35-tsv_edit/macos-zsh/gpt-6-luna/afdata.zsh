#!/bin/zsh
emulate -L zsh
setopt no_unset

if (( $# != 2 )); then
  print -u2 -r -- 'usage: solution.zsh ROOT ID'
  exit 2
fi

root_arg=$1
id_arg=$2
if [[ ! -d "$root_arg" || -L "$root_arg" ]]; then
  print -u2 -r -- 'invalid ROOT'
  exit 1
fi
root_abs=$(builtin cd -P -- "$root_arg" && builtin pwd -P)
rc=$?
if (( rc != 0 )) || [[ -z "$root_abs" ]]; then
  print -u2 -r -- 'invalid ROOT'
  exit 1
fi
input_path="$root_abs/jobs.tsv"
if [[ -L "$input_path" || ! -f "$input_path" ]]; then
  print -u2 -r -- 'invalid jobs.tsv'
  exit 1
fi

# afdata is the authoritative UTF-8/TSV parser and validates row widths,
# required columns, and the exact unique ID match before any write is staged.
match_result=$(afdata query "$input_path" --input-format tsv \
  --require-column id --require-column state \
  --where /id --equals-text="$id_arg" --min-count 1 --max-count 1 --raw)
rc=$?
if (( rc != 0 )) || [[ -z "$match_result" ]]; then
  print -u2 -r -- 'invalid TSV or ID does not identify exactly one record'
  exit 1
fi

# Parse the same validated bytes in byte mode to locate only the state payload,
# without serializing or normalizing any other field.
export LC_ALL=C
IFS= read -r -d '' input_data < "$input_path"
read_rc=$?
# EOF is expected; read still assigns the complete input when the delimiter is absent.
if (( read_rc > 1 )); then
  print -u2 -r -- 'cannot read jobs.tsv'
  exit 1
fi
input_len=${#input_data}
if (( input_len == 0 )); then
  print -u2 -r -- 'empty jobs.tsv'
  exit 1
fi

p=1
rec_num=1
field_num=1
need_field=1
header_names=()
id_col=0
state_col=0
record_id=''
record_state=''
state_first=0
state_after=0
found_count=0
target_state=''
target_first=0
target_after=0

while (( need_field )); do
  if (( p > input_len + 1 )); then
    print -u2 -r -- 'malformed TSV'
    exit 1
  fi
  field_value=''
  if (( rec_num == 1 || field_num == id_col || field_num == state_col )); then
    decode_field=1
  else
    decode_field=0
  fi

  quoted=0
  if (( p <= input_len )) && [[ ${input_data[p]} == '"' ]]; then
    quoted=1
    quote_closed=0
    p=$((p + 1))
    content_first=$p
    while (( p <= input_len )); do
      byte=${input_data[p]}
      if [[ $byte == '"' ]]; then
        if (( p < input_len )) && [[ ${input_data[p+1]} == '"' ]]; then
          if (( decode_field )); then field_value+='"'; fi
          p=$((p + 2))
          continue
        fi
        content_after=$p
        quote_closed=1
        p=$((p + 1))
        break
      fi
      if [[ $byte == $'\r' ]]; then
        if (( p >= input_len )) || [[ ${input_data[p+1]} != $'\n' ]]; then
          print -u2 -r -- 'malformed TSV'
          exit 1
        fi
        if (( decode_field )); then field_value+=$'\r\n'; fi
        p=$((p + 2))
        continue
      fi
      if (( decode_field )); then field_value+=$byte; fi
      p=$((p + 1))
    done
    if (( quote_closed == 0 )); then
      print -u2 -r -- 'malformed TSV'
      exit 1
    fi
    field_first=$content_first
    field_after=$content_after
    if (( p <= input_len )); then
      byte=${input_data[p]}
      if [[ $byte != $'\t' && $byte != $'\n' ]]; then
        if [[ $byte == $'\r' ]] && (( p < input_len )) && [[ ${input_data[p+1]} == $'\n' ]]; then
          :
        else
          print -u2 -r -- 'malformed TSV'
          exit 1
        fi
      fi
    fi
  else
    field_first=$p
    while (( p <= input_len )); do
      byte=${input_data[p]}
      if [[ $byte == $'\t' || $byte == $'\n' ]]; then
        break
      fi
      if [[ $byte == $'\r' ]]; then
        if (( p < input_len )) && [[ ${input_data[p+1]} == $'\n' ]]; then
          break
        fi
        print -u2 -r -- 'malformed TSV'
        exit 1
      fi
      if [[ $byte == '"' ]]; then
        print -u2 -r -- 'malformed TSV'
        exit 1
      fi
      if (( decode_field )); then field_value+=$byte; fi
      p=$((p + 1))
    done
    field_after=$p
  fi

  if (( rec_num == 1 )); then
    header_names+=("$field_value")
  else
    if (( field_num == id_col )); then record_id=$field_value; fi
    if (( field_num == state_col )); then
      record_state=$field_value
      state_first=$field_first
      state_after=$field_after
    fi
  fi

  # Determine field/record delimiter, including the unterminated final record.
  if (( p > input_len )); then
    delim='eof'
  else
    byte=${input_data[p]}
    if [[ $byte == $'\t' ]]; then
      delim='tab'
    elif [[ $byte == $'\n' ]]; then
      delim='lf'
    elif [[ $byte == $'\r' ]] && (( p < input_len )) && [[ ${input_data[p+1]} == $'\n' ]]; then
      delim='crlf'
    else
      print -u2 -r -- 'malformed TSV'
      exit 1
    fi
  fi

  if [[ $delim == tab ]]; then
    p=$((p + 1))
    field_num=$((field_num + 1))
    continue
  fi

  if (( rec_num == 1 )); then
    if (( field_num != ${#header_names} )); then
      print -u2 -r -- 'malformed header'
      exit 1
    fi
    for (( h = 1; h <= ${#header_names}; h++ )); do
      if [[ -z ${header_names[h]} ]]; then
        print -u2 -r -- 'empty header name'
        exit 1
      fi
      for (( k = 1; k < h; k++ )); do
        if [[ ${header_names[h]} == "${header_names[k]}" ]]; then
          print -u2 -r -- 'duplicate header name'
          exit 1
        fi
      done
      if [[ ${header_names[h]} == id ]]; then id_col=$h; fi
      if [[ ${header_names[h]} == state ]]; then state_col=$h; fi
    done
    if (( id_col == 0 || state_col == 0 )); then
      print -u2 -r -- 'missing id or state header'
      exit 1
    fi
  else
    if (( field_num != ${#header_names} )); then
      print -u2 -r -- 'wrong TSV row width'
      exit 1
    fi
    if [[ $record_id == "$id_arg" ]]; then
      found_count=$((found_count + 1))
      target_state=$record_state
      target_first=$state_first
      target_after=$state_after
    fi
  fi

  if [[ $delim == lf ]]; then
    p=$((p + 1))
    rec_num=$((rec_num + 1))
    field_num=1
    record_id=''
    record_state=''
    state_first=0
    state_after=0
    if (( p <= input_len )); then
      continue
    fi
  elif [[ $delim == crlf ]]; then
    p=$((p + 2))
    rec_num=$((rec_num + 1))
    field_num=1
    record_id=''
    record_state=''
    state_first=0
    state_after=0
    if (( p <= input_len )); then
      continue
    fi
  fi
  need_field=0
done

if (( found_count != 1 )); then
  print -u2 -r -- 'ID does not identify exactly one record'
  exit 1
fi
if [[ $target_state == done ]]; then
  exit 0
fi
if (( target_first < 1 || target_after < target_first || target_after > input_len + 1 )); then
  print -u2 -r -- 'cannot locate state field'
  exit 1
fi

new_data=''
if (( target_first > 1 )); then
  new_data=${input_data[1,$((target_first - 1))]}
fi
new_data+='done'
if (( target_after <= input_len )); then
  new_data+=${input_data[$target_after,$input_len]}
fi

tmp_path=''
trap 'if [[ -n "$tmp_path" && -e "$tmp_path" ]]; then rm -f "$tmp_path"; fi' EXIT
tmp_path=$(mktemp "$root_abs/.jobs.tsv.XXXXXXXX")
rc=$?
if (( rc != 0 )) || [[ -z "$tmp_path" ]]; then
  print -u2 -r -- 'cannot stage jobs.tsv'
  exit 1
fi
cp -p "$input_path" "$tmp_path"
rc=$?
if (( rc != 0 )); then
  rm -f "$tmp_path"
  cleanup_rc=$?
  if (( cleanup_rc == 0 )); then tmp_path=''; else print -u2 -r -- 'cannot remove staged jobs.tsv'; fi
  print -u2 -r -- 'cannot preserve jobs.tsv metadata'
  exit 1
fi
printf '%s' "$new_data" > "$tmp_path"
rc=$?
if (( rc != 0 )); then
  rm -f "$tmp_path"
  cleanup_rc=$?
  if (( cleanup_rc == 0 )); then tmp_path=''; else print -u2 -r -- 'cannot remove staged jobs.tsv'; fi
  print -u2 -r -- 'cannot write staged jobs.tsv'
  exit 1
fi
mv -f "$tmp_path" "$input_path"
rc=$?
if (( rc != 0 )); then
  rm -f "$tmp_path"
  cleanup_rc=$?
  if (( cleanup_rc == 0 )); then tmp_path=''; else print -u2 -r -- 'cannot remove staged jobs.tsv'; fi
  print -u2 -r -- 'cannot publish jobs.tsv'
  exit 1
fi
tmp_path=''
exit 0
