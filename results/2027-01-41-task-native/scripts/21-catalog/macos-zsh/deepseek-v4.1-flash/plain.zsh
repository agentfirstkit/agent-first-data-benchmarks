#!/bin/zsh -f
emulate -L zsh
setopt NULL_GLOB
setopt GLOB_DOTS
export LC_ALL=C

typeset -g _json_esc=''
typeset -g _tmp_file=''

fail() {
  print -u2 -- "solution.zsh: $*"
  exit 1
}

cleanup() {
  if [[ -n $_tmp_file && -e $_tmp_file ]]; then
    rm -f -- "$_tmp_file" 2>/dev/null
  fi
  return 0
}

json_escape_into() {
  local s=$1
  local c hex i
  local -a chars

  # Escape JSON's mandatory characters first.  Replacing the backslash
  # before the quote keeps the backslashes introduced by later escapes intact.
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\b'/\\b}
  s=${s//$'\f'/\\f}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}

  # Escape any remaining C0 control characters byte by byte.
  if [[ $s == *[$'\x01'-$'\x1f']* ]]; then
    chars=()
    for (( i = 1; i <= ${#s}; i++ )); do
      c=${s[i]}
      case $c in
        [$'\x01'-$'\x07']|$'\x0b'|[$'\x0e'-$'\x1f'])
          printf -v hex '%02x' "'$c"
          chars+=("\\u00$hex")
          ;;
        *)
          chars+=("$c")
          ;;
      esac
    done
    s="${(j::)chars}"
  fi

  _json_esc=$s
}

if (( $# != 1 )); then
  fail "usage: solution.zsh ROOT"
fi

root=$1
[[ -n $root ]] || fail "ROOT is empty"
[[ -d $root ]] || fail "ROOT is not a directory"
cd -P -- "$root" 2>/dev/null || fail "cannot enter ROOT"
root_dir=$PWD

[[ -d drawings ]] || fail "drawings is not a directory"
[[ -r drawings && -x drawings ]] || fail "drawings is not readable"

# Validate that every directory that must be traversed is readable/searchable.
typeset -a dirs
dirs=( drawings drawings/**/*(DN/) )
for dir in "${dirs[@]}"; do
  [[ -d $dir ]] || fail "invalid directory: $dir"
  [[ -r $dir && -x $dir ]] || fail "directory is not readable: $dir"
done

# Collect every plain file ending in the exact suffix .svg, including dotfiles.
typeset -a files
files=( drawings/**/*.svg(D.) )

# Reject unexpected non-regular matches (the . qualifier already selects plain files).
for file in "${files[@]}"; do
  [[ -f $file && ! -L $file ]] || fail "not a regular file: $file"
done

# In the C locale byte order is identical to Unicode code point order for UTF-8.
files=( "${(@o)files}" )

catalog="$root_dir/catalog.json"
if [[ -e $catalog || -L $catalog ]]; then
  [[ ! -L $catalog && -f $catalog ]] || fail "catalog.json is not a regular file"
fi

# Build the complete JSON before touching the filesystem.
typeset -a entries lines
entries=()
for file in "${files[@]}"; do
  rel=${file#drawings/}
  json_escape_into "$rel"
  entries+=("\"$_json_esc\"")
done

typeset content
if (( ${#entries} == 0 )); then
  content='[]'
else
  lines=( '[' )
  integer n=${#entries} i
  for (( i = 1; i <= n; i++ )); do
    if (( i < n )); then
      lines+=("  ${entries[i]},")
    else
      lines+=("  ${entries[i]}")
    fi
  done
  lines+=( ']' )
  content="${(F)lines}"
fi

trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM
trap 'cleanup; exit 129' HUP

if ! _tmp_file=$(mktemp "$root_dir/.catalog.json.XXXXXX"); then
  _tmp_file=''
  fail "cannot create temporary file"
fi

if ! printf '%s\n' "$content" >| "$_tmp_file"; then
  fail "cannot write temporary file"
fi

if ! mv -f "$_tmp_file" "$catalog"; then
  fail "cannot replace catalog.json"
fi

_tmp_file=''
exit 0
