#!/bin/zsh
# Build ROOT/ready.json from the ready rows in ROOT/jobs.csv.

emulate -L zsh
setopt NO_UNSET

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

tmp_path=''
cleanup() {
  if [[ -n "$tmp_path" ]]; then
    rm -f "$tmp_path"
    local cleanup_status=$?
    (( cleanup_status == 0 )) || print -u2 -r -- 'solution.zsh: could not remove temporary report'
    tmp_path=''
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

(( $# == 1 )) || fail 'usage: solution.zsh ROOT'
root_arg=$1
[[ -n "$root_arg" ]] || fail 'ROOT must be a directory'
if [[ "$root_arg" == /* ]]; then
  root_path=$root_arg
else
  root_path="./$root_arg"
fi
[[ -d "$root_path" && ! -L "$root_path" ]] || fail 'ROOT is not a regular directory'
csv_path="$root_path/jobs.csv"
out_path="$root_path/ready.json"
[[ -f "$csv_path" && ! -L "$csv_path" && -r "$csv_path" ]] || fail 'jobs.csv is missing or is not a readable regular file'
if [[ -e "$out_path" || -L "$out_path" ]]; then
  [[ -f "$out_path" && ! -L "$out_path" ]] || fail 'ready.json exists and is not a regular file'
fi

# Validate encoding and rule out NUL, which shell strings cannot represent.
iconv -f UTF-8 -t UTF-8 "$csv_path" >/dev/null 2>/dev/null
cmd_status=$?
(( cmd_status == 0 )) || fail 'jobs.csv is not valid UTF-8'
byte_dump=$(od -An -v -tu1 "$csv_path")
cmd_status=$?
(( cmd_status == 0 )) || fail 'could not read jobs.csv'
for byte in ${=byte_dump}; do
  [[ "$byte" != 0 ]] || fail 'jobs.csv contains a NUL byte'
done

# Read all bytes as one string (NUL has already been rejected).
csv_data=''
IFS= read -r -d '' csv_data < "$csv_path"
cmd_status=$?
(( cmd_status == 1 )) || fail 'could not read jobs.csv'

fields=()
header_fields=()
header_done=0
id_index=0
state_index=0
title_index=0
json_out='['
json_count=0

json_quote() {
  local text=$1 ch cp hex
  local -i pos length
  json_out+='"'
  length=${#text}
  for (( pos=1; pos<=length; pos++ )); do
    ch=${text[$pos]}
    case "$ch" in
      '"') json_out+='\"' ;;
      '\') json_out+='\\' ;;
      $'\b') json_out+='\b' ;;
      $'\f') json_out+='\f' ;;
      $'\n') json_out+='\n' ;;
      $'\r') json_out+='\r' ;;
      $'\t') json_out+='\t' ;;
      *)
        printf -v cp '%d' "'$ch"
        if (( cp < 32 )); then
          printf -v hex '%04x' "$cp"
          json_out+="\\u${hex}"
        else
          json_out+="$ch"
        fi
        ;;
    esac
  done
  json_out+='"'
}

finish_record() {
  local -i i j found
  if (( ! header_done )); then
    (( ${#fields[@]} > 0 )) || fail 'missing CSV header'
    header_fields=( "${fields[@]}" )
    for (( i=1; i<=${#header_fields[@]}; i++ )); do
      [[ -n "${header_fields[$i]}" ]] || fail 'CSV header names must be nonempty'
      for (( j=1; j<i; j++ )); do
        [[ "${header_fields[$i]}" != "${header_fields[$j]}" ]] || fail 'CSV header names must be unique'
      done
    done
    for (( i=1; i<=${#header_fields[@]}; i++ )); do
      case "${header_fields[$i]}" in
        id) id_index=$i ;;
        state) state_index=$i ;;
        title) title_index=$i ;;
      esac
    done
    (( id_index > 0 && state_index > 0 && title_index > 0 )) || fail 'CSV header must include id, state, and title'
    header_done=1
  else
    (( ${#fields[@]} == ${#header_fields[@]} )) || fail 'CSV row has the wrong number of fields'
    if [[ "${fields[$state_index]}" == ready ]]; then
      (( json_count == 0 )) || json_out+=','
      json_out+='{'
      json_quote 'id'
      json_out+=':'
      json_quote "${fields[$id_index]}"
      json_out+=','
      json_quote 'title'
      json_out+=':'
      json_quote "${fields[$title_index]}"
      json_out+='}'
      (( json_count++ ))
    fi
  fi
  fields=()
}

# CSV parser states: 0=field start, 1=unquoted, 2=quoted, 3=after quote.
local_state=0
row_started=0
field=''
typeset -i pos char_count
char_count=${#csv_data}
for (( pos=1; pos<=char_count; pos++ )); do
  ch=${csv_data[$pos]}
  case $local_state in
    0)
      case "$ch" in
        '"') local_state=2; row_started=1 ;;
        ',') fields+=( "$field" ); field=''; row_started=1 ;;
        $'\n') fields+=( "$field" ); finish_record; field=''; row_started=0 ;;
        $'\r')
          (( pos < char_count )) || fail 'bare CR in CSV'
          next_ch=${csv_data[$((pos+1))]}
          [[ "$next_ch" == $'\n' ]] || fail 'bare CR in CSV'
          fields+=( "$field" ); finish_record; field=''; row_started=0
          (( pos++ ))
          ;;
        *) field+="$ch"; local_state=1; row_started=1 ;;
      esac
      ;;
    1)
      case "$ch" in
        ',') fields+=( "$field" ); field=''; local_state=0; row_started=1 ;;
        '"') fail 'quote in an unquoted CSV field' ;;
        $'\n') fields+=( "$field" ); finish_record; field=''; local_state=0; row_started=0 ;;
        $'\r')
          (( pos < char_count )) || fail 'bare CR in CSV'
          next_ch=${csv_data[$((pos+1))]}
          [[ "$next_ch" == $'\n' ]] || fail 'bare CR in CSV'
          fields+=( "$field" ); finish_record; field=''; local_state=0; row_started=0
          (( pos++ ))
          ;;
        *) field+="$ch"; row_started=1 ;;
      esac
      ;;
    2)
      if [[ "$ch" == '"' ]]; then
        if (( pos < char_count )) && [[ "${csv_data[$((pos+1))]}" == '"' ]]; then
          field+='"'
          (( pos++ ))
        else
          local_state=3
        fi
      elif [[ "$ch" == $'\r' ]]; then
        (( pos < char_count )) || fail 'bare CR in quoted CSV field'
        next_ch=${csv_data[$((pos+1))]}
        [[ "$next_ch" == $'\n' ]] || fail 'bare CR in quoted CSV field'
        field+=$'\r\n'
        (( pos++ ))
      else
        field+="$ch"
      fi
      row_started=1
      ;;
    3)
      case "$ch" in
        ',') fields+=( "$field" ); field=''; local_state=0; row_started=1 ;;
        $'\n') fields+=( "$field" ); finish_record; field=''; local_state=0; row_started=0 ;;
        $'\r')
          (( pos < char_count )) || fail 'bare CR in CSV'
          next_ch=${csv_data[$((pos+1))]}
          [[ "$next_ch" == $'\n' ]] || fail 'bare CR in CSV'
          fields+=( "$field" ); finish_record; field=''; local_state=0; row_started=0
          (( pos++ ))
          ;;
        *) fail 'unexpected character after a quoted CSV field' ;;
      esac
      ;;
  esac
done
(( local_state != 2 )) || fail 'unterminated quoted CSV field'
if (( row_started )); then
  fields+=( "$field" )
  finish_record
fi
(( header_done )) || fail 'missing CSV header'
json_out+=']'
json_out+=$'\n'

# No filesystem changes occur before the complete CSV and report are validated.
umask 077
tmp_path=$(mktemp "$root_path/.ready.json.XXXXXXXX")
cmd_status=$?
(( cmd_status == 0 )) || fail 'could not create a temporary report'
printf '%s' "$json_out" > "$tmp_path"
cmd_status=$?
(( cmd_status == 0 )) || fail 'could not write the temporary report'
mv -f "$tmp_path" "$out_path"
cmd_status=$?
(( cmd_status == 0 )) || fail 'could not replace ready.json'
tmp_path=''
exit 0
