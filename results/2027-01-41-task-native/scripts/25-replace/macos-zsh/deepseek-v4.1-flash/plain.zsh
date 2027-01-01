#!/bin/zsh

emulate -L zsh
setopt no_multibyte

fail() {
  print -u2 -r -- "$1"
  exit 1
}

# Validate the named shell variable as strict UTF-8. Converting to UTF-16
# makes iconv reject overlongs, surrogates, out-of-range values, and truncation.
validate_utf8_var() {
  local __name=$1
  {
    printf '%s' "${(P)__name}" 2>/dev/null | \
      iconv -f UTF-8 -t UTF-16LE >/dev/null 2>/dev/null
  }
}

if (( $# != 3 )); then
  fail "usage: solution.zsh ROOT OLD NEW"
fi

arg_root=$1
arg_old=$2
arg_new=$3

if [[ -z $arg_root ]]; then
  fail "ROOT must be nonempty"
fi
if [[ -z $arg_old ]]; then
  fail "OLD must be nonempty"
fi

if ! validate_utf8_var arg_root; then
  fail "ROOT is not valid UTF-8"
fi
if ! validate_utf8_var arg_old; then
  fail "OLD is not valid UTF-8"
fi
if ! validate_utf8_var arg_new; then
  fail "NEW is not valid UTF-8"
fi

root_check=$arg_root
while [[ $root_check == */ && $root_check != / ]]; do
  root_check=${root_check%/}
done

if [[ -L $root_check || ! -d $arg_root || ! -r $arg_root || ! -x $arg_root ]]; then
  fail "ROOT must be a readable, accessible directory"
fi

notes="${arg_root%/}/notes.txt"

if [[ -L $notes || ! -f $notes || ! -r $notes || ! -w $notes ]]; then
  fail "ROOT/notes.txt must be a readable, writable regular file"
fi

if ! zmodload zsh/mapfile; then
  fail "could not load zsh/mapfile"
fi

file_data=${mapfile[$notes]}

if ! validate_utf8_var file_data; then
  fail "notes.txt is not valid UTF-8"
fi

if [[ $file_data != *"$arg_old"* ]]; then
  fail "OLD was not found in notes.txt"
fi

prefix=${file_data%%"$arg_old"*}
offset=${#prefix}
old_len=${#arg_old}
total_len=${#file_data}

# Check from the byte after the first match so overlapping matches are rejected.
if (( offset + 1 < total_len )); then
  remainder=${file_data[$((offset + 2)),-1]}
  if [[ $remainder == *"$arg_old"* ]]; then
    fail "OLD occurs more than once in notes.txt"
  fi
fi

if (( offset + old_len < total_len )); then
  suffix=${file_data[$((offset + old_len + 1)),-1]}
else
  suffix=
fi

replacement="${prefix}${arg_new}${suffix}"

if ! printf '%s' "$replacement" > "$notes"; then
  fail "could not write notes.txt"
fi

exit 0
