#!/bin/zsh -f
# Update the state column of the unique matching record in ROOT/jobs.tsv.

emulate -L zsh
setopt no_unset
setopt multibyte

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# != 2 )); then
  fail 'usage: solution.zsh ROOT ID'
fi
root=$1
wanted_id=$2
if [[ "$root" != /* ]]; then
  root="$PWD/$root"
fi

if [[ ! -d "$root" || -L "$root" ]]; then
  fail 'ROOT must be a directory without a symlink'
fi
file="$root/jobs.tsv"
if [[ -L "$file" || ! -f "$file" ]]; then
  fail 'ROOT/jobs.tsv must be a regular file without a symlink'
fi

# Validate encoding on the original bytes, before shell parsing.
iconv -f UTF-8 -t UTF-8 "$file" >/dev/null
if (( $? != 0 )); then
  fail 'jobs.tsv is not valid UTF-8'
fi

# Read without removing line endings. Comparing byte counts also detects NUL,
# which shell variables cannot represent.
IFS= read -r -d '' data < "$file"
read_status=$?
if (( read_status != 1 )); then
  fail 'could not read jobs.tsv'
fi
file_bytes=$(wc -c < "$file")
if (( $? != 0 )); then
  fail 'could not measure jobs.tsv'
fi
shell_bytes=$(print -rn -- "$data" | wc -c)
if (( $? != 0 )); then
  fail 'could not measure jobs.tsv contents'
fi
file_bytes=${file_bytes//[[:space:]]/}
shell_bytes=${shell_bytes//[[:space:]]/}
if [[ "$file_bytes" != "$shell_bytes" ]]; then
  fail 'jobs.tsv contains bytes not representable by the shell'
fi

# Byte indexing makes all untouched UTF-8 bytes pass through exactly.
export LC_ALL=C
n=${#data}
if (( n == 0 )); then
  fail 'jobs.tsv is empty'
fi

typeset -a field_values field_starts field_ends field_quoted header_values
field_values=()
field_starts=()
field_ends=()
field_quoted=()
header_values=()
record_number=0
id_column=0
state_column=0
match_count=0
already_done=0
target_start=0
target_end=0
target_quoted=0

finish_record() {
  local count i j name
  count=${#field_values}
  if (( count == 0 )); then
    fail 'malformed empty record'
  fi
  (( record_number += 1 ))
  if (( record_number == 1 )); then
    header_values=("${field_values[@]}")
    for (( i = 1; i <= count; i++ )); do
      name=${header_values[i]}
      if [[ -z "$name" ]]; then
        fail 'header names must be nonempty'
      fi
      for (( j = 1; j < i; j++ )); do
        if [[ "$name" == "${header_values[j]}" ]]; then
          fail 'header names must be unique'
        fi
      done
      if [[ "$name" == id ]]; then
        id_column=$i
      fi
      if [[ "$name" == state ]]; then
        state_column=$i
      fi
    done
    if (( id_column == 0 || state_column == 0 )); then
      fail 'header must include id and state'
    fi
  else
    if (( count != ${#header_values} )); then
      fail 'record width does not match the header'
    fi
    if [[ "${field_values[id_column]}" == "$wanted_id" ]]; then
      (( match_count += 1 ))
      if (( match_count > 1 )); then
        fail 'more than one record matches ID'
      fi
      target_start=${field_starts[state_column]}
      target_end=${field_ends[state_column]}
      target_quoted=${field_quoted[state_column]}
      if [[ "${field_values[state_column]}" == done ]]; then
        already_done=1
      else
        already_done=0
      fi
    fi
  fi
  field_values=()
  field_starts=()
  field_ends=()
  field_quoted=()
}

# Parser states: 0 unquoted, 1 quoted, 2 immediately after closing quote.
index=1
row_open=1
field_start=1
field_value=''
field_state=0
field_is_quoted=0
while (( index <= n )); do
  char=${data[index]}
  if (( field_state == 1 )); then
    if [[ "$char" == '"' ]]; then
      next_index=$(( index + 1 ))
      if (( next_index <= n )) && [[ "${data[next_index]}" == '"' ]]; then
        field_value+='"'
        index=$(( index + 2 ))
      else
        field_state=2
        index=$(( index + 1 ))
      fi
    elif [[ "$char" == $'\r' ]]; then
      next_index=$(( index + 1 ))
      if (( next_index > n )) || [[ "${data[next_index]}" != $'\n' ]]; then
        fail 'bare carriage return in jobs.tsv'
      fi
      field_value+=$'\r\n'
      index=$(( index + 2 ))
    else
      field_value+="$char"
      index=$(( index + 1 ))
    fi
    continue
  fi

  if (( field_state == 2 )); then
    if [[ "$char" == $'\t' ]]; then
      field_values+=("$field_value")
      field_starts+=("$field_start")
      field_ends+=("$(( index - 1 ))")
      field_quoted+=(1)
      index=$(( index + 1 ))
      field_start=$index
      field_value=''
      field_state=0
      field_is_quoted=0
      continue
    elif [[ "$char" == $'\n' ]]; then
      field_values+=("$field_value")
      field_starts+=("$field_start")
      field_ends+=("$(( index - 1 ))")
      field_quoted+=(1)
      finish_record
      index=$(( index + 1 ))
      if (( index <= n )); then
        field_start=$index
        field_value=''
        field_state=0
        field_is_quoted=0
        row_open=1
      else
        row_open=0
      fi
      continue
    elif [[ "$char" == $'\r' ]]; then
      next_index=$(( index + 1 ))
      if (( next_index > n )) || [[ "${data[next_index]}" != $'\n' ]]; then
        fail 'bare carriage return in jobs.tsv'
      fi
      field_values+=("$field_value")
      field_starts+=("$field_start")
      field_ends+=("$(( index - 1 ))")
      field_quoted+=(1)
      finish_record
      index=$(( index + 2 ))
      if (( index <= n )); then
        field_start=$index
        field_value=''
        field_state=0
        field_is_quoted=0
        row_open=1
      else
        row_open=0
      fi
      continue
    else
      fail 'characters after a closing quote'
    fi
  fi

  if [[ "$char" == '"' ]]; then
    if (( index != field_start )); then
      fail 'quote in an unquoted field'
    fi
    field_state=1
    field_is_quoted=1
    index=$(( index + 1 ))
  elif [[ "$char" == $'\t' ]]; then
    field_values+=("$field_value")
    field_starts+=("$field_start")
    field_ends+=("$(( index - 1 ))")
    field_quoted+=(0)
    index=$(( index + 1 ))
    field_start=$index
    field_value=''
    field_state=0
    field_is_quoted=0
  elif [[ "$char" == $'\n' ]]; then
    field_values+=("$field_value")
    field_starts+=("$field_start")
    field_ends+=("$(( index - 1 ))")
    field_quoted+=(0)
    finish_record
    index=$(( index + 1 ))
    if (( index <= n )); then
      field_start=$index
      field_value=''
      field_state=0
      field_is_quoted=0
      row_open=1
    else
      row_open=0
    fi
  elif [[ "$char" == $'\r' ]]; then
    next_index=$(( index + 1 ))
    if (( next_index > n )) || [[ "${data[next_index]}" != $'\n' ]]; then
      fail 'bare carriage return in jobs.tsv'
    fi
    field_values+=("$field_value")
    field_starts+=("$field_start")
    field_ends+=("$(( index - 1 ))")
    field_quoted+=(0)
    finish_record
    index=$(( index + 2 ))
    if (( index <= n )); then
      field_start=$index
      field_value=''
      field_state=0
      field_is_quoted=0
      row_open=1
    else
      row_open=0
    fi
  else
    field_value+="$char"
    index=$(( index + 1 ))
  fi
done

if (( row_open )); then
  if (( field_state == 1 )); then
    fail 'unterminated quoted field'
  fi
  field_values+=("$field_value")
  field_starts+=("$field_start")
  field_ends+=("$n")
  field_quoted+=("$field_is_quoted")
  finish_record
fi

if (( record_number == 0 )); then
  fail 'jobs.tsv has no header record'
fi
if (( match_count != 1 )); then
  fail 'ID must match exactly one record'
fi

if (( already_done )); then
  exit 0
fi

if (( target_quoted )); then
  replacement='"done"'
else
  replacement='done'
fi
prefix=''
suffix=''
if (( target_start > 1 )); then
  prefix=${data[1,$(( target_start - 1 ))]}
fi
suffix_start=$(( target_end + 1 ))
if (( suffix_start <= n )); then
  suffix=${data[$suffix_start,$n]}
fi
new_data="$prefix$replacement$suffix"

tmp=''
cleanup() {
  if [[ -n "$tmp" && -e "$tmp" ]]; then
    rm -f "$tmp"
    if (( $? != 0 )); then
      print -u2 -r -- 'solution.zsh: could not remove the temporary file'
    fi
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp "$root/.jobs.tsv.XXXXXXXX")
if (( $? != 0 )) || [[ -z "$tmp" ]]; then
  fail 'could not create a temporary file in ROOT'
fi
cp -p "$file" "$tmp"
if (( $? != 0 )); then
  fail 'could not prepare the replacement file'
fi
print -rn -- "$new_data" > "$tmp"
if (( $? != 0 )); then
  fail 'could not write the replacement file'
fi
mv -f "$tmp" "$file"
if (( $? != 0 )); then
  fail 'could not replace jobs.tsv'
fi
tmp=''
exit 0
