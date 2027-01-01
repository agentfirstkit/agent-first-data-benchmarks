#!/bin/zsh

emulate -LR zsh
setopt extendedglob nullglob pipefail
export LC_ALL=C

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# != 1 )); then
  fail 'usage: solution.zsh ROOT'
fi

if ! builtin cd -P -- "$1"; then
  fail 'ROOT must be an accessible directory'
fi
root=$(builtin pwd -P)
if (( $? != 0 )); then
  fail 'cannot resolve ROOT'
fi

if [[ -L data || ! -d data ]]; then
  fail 'ROOT/data must be a directory and not a symbolic link'
fi

if [[ -L inventory.json ]]; then
  fail 'ROOT/inventory.json must not be a symbolic link'
elif [[ -e inventory.json && ! -f inventory.json ]]; then
  fail 'ROOT/inventory.json exists and is not a regular file'
fi

# Zsh's recursive glob is sorted; LC_ALL=C makes that bytewise/ordinal order.
# The dot qualifier selects regular files only, while D includes hidden entries.
files=( data/**/*.txt(D.) )
relative_files=()
for file_path in "${files[@]}"; do
  relative_path=${file_path#data/}
  printf '%s' "$relative_path" | iconv -f UTF-8 -t UTF-8 >/dev/null
  if (( $? != 0 )); then
    fail 'a matching filename is not valid UTF-8'
  fi
  relative_files+=( "$relative_path" )
done

tmp_path=''
cleanup() {
  if [[ -n "$tmp_path" && -e "$tmp_path" ]]; then
    command rm -f -- "$tmp_path"
    if (( $? != 0 )); then
      print -u2 -r -- 'solution.zsh: could not remove temporary file'
    fi
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# Keep the descriptor in a global so the JSON string writer can use it.
outfd=''
write_json_string() {
  local string_value="$1" index character code
  printf '"' >&$outfd || return 1
  for (( index = 1; index <= ${#string_value}; index++ )); do
    character=${string_value[index]}
    case "$character" in
      '"')      printf '%s' '\"' >&$outfd || return 1 ;;
      $'\\')   printf '%s' '\\' >&$outfd || return 1 ;;
      $'\b')   printf '%s' '\b' >&$outfd || return 1 ;;
      $'\f')   printf '%s' '\f' >&$outfd || return 1 ;;
      $'\n')   printf '%s' '\n' >&$outfd || return 1 ;;
      $'\r')   printf '%s' '\r' >&$outfd || return 1 ;;
      $'\t')   printf '%s' '\t' >&$outfd || return 1 ;;
      *)
        if [[ "$character" == [[:cntrl:]] ]]; then
          printf -v code '%d' "'$character"
          if (( $? != 0 )); then
            return 1
          fi
          printf '\\u%04x' "$code" >&$outfd || return 1
        else
          printf '%s' "$character" >&$outfd || return 1
        fi
        ;;
    esac
  done
  printf '"' >&$outfd || return 1
}

# All input validation is complete before creating this file.
tmp_path=$(command mktemp "$root/.inventory.json.tmp.XXXXXXXX")
if (( $? != 0 )) || [[ -z "$tmp_path" ]]; then
  fail 'could not create a temporary output file'
fi
exec {outfd}>"$tmp_path"
if (( $? != 0 )); then
  fail 'could not open the temporary output file'
fi

printf '[' >&$outfd
if (( $? != 0 )); then
  fail 'could not write inventory.json'
fi
for (( index = 1; index <= ${#relative_files}; index++ )); do
  printf '\n  ' >&$outfd
  if (( $? != 0 )); then
    fail 'could not write inventory.json'
  fi
  if ! write_json_string "${relative_files[index]}"; then
    fail 'could not write inventory.json'
  fi
  if (( index < ${#relative_files} )); then
    printf ',' >&$outfd
    if (( $? != 0 )); then
      fail 'could not write inventory.json'
    fi
  fi
done
if (( ${#relative_files} > 0 )); then
  printf '\n' >&$outfd
  if (( $? != 0 )); then
    fail 'could not write inventory.json'
  fi
fi
printf ']\n' >&$outfd
if (( $? != 0 )); then
  fail 'could not write inventory.json'
fi
exec {outfd}>&-
if (( $? != 0 )); then
  fail 'could not close the temporary output file'
fi

command mv -f -- "$tmp_path" "$root/inventory.json"
if (( $? != 0 )); then
  fail 'could not replace inventory.json'
fi
tmp_path=''
exit 0
