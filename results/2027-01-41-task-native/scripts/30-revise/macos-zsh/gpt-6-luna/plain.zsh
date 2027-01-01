#!/bin/zsh -f

emulate -LR zsh
setopt pipefail

fail() {
  print -ru2 -- "$1"
  exit 1
}

if (( $# != 3 )); then
  fail 'usage: solution.zsh ROOT OLD NEW'
fi

root=$1
old=$2
new=$3
[[ -n "$root" ]] || fail 'ROOT must not be empty'
[[ -n "$old" ]] || fail 'OLD must not be empty'

# Prefix relative paths so names beginning with a dash remain literal paths.
if [[ "$root" == /* ]]; then
  root_dir=$root
else
  root_dir=./$root
fi
[[ -d "$root_dir" && ! -L "$root_dir" ]] || fail 'ROOT must be a directory, not a link'
message=$root_dir/message.txt
[[ -f "$message" && ! -L "$message" ]] || fail 'message.txt must be a regular file, not a link'
[[ -r "$message" ]] || fail 'message.txt is not readable'

# Validate UTF-8 without rewriting the input, and validate both literal arguments.
if ! iconv -f UTF-8 -t UTF-8 "$message" >/dev/null 2>/dev/null; then
  fail 'message.txt is not valid UTF-8'
fi
if ! print -rn -- "$old" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>/dev/null; then
  fail 'OLD is not valid UTF-8'
fi
if ! print -rn -- "$new" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>/dev/null; then
  fail 'NEW is not valid UTF-8'
fi

# Work on hexadecimal bytes so line endings, NULs, and final newlines survive exactly.
if ! data_hex=$(od -An -v -tx1 "$message"); then
  fail 'could not read message.txt'
fi
data_hex=${data_hex//[[:space:]]/}
if ! old_hex=$(print -rn -- "$old" | od -An -v -tx1); then
  fail 'could not encode OLD'
fi
old_hex=${old_hex//[[:space:]]/}
if ! new_hex=$(print -rn -- "$new" | od -An -v -tx1); then
  fail 'could not encode NEW'
fi
new_hex=${new_hex//[[:space:]]/}

# Search bytewise; advancing past each match counts nonoverlapping occurrences.
rest=$data_hex
before_all=''
match_count=0
while [[ "$rest" == *${old_hex}* ]]; do
  before=${rest%%${old_hex}*}
  after=${rest#*${old_hex}}
  (( match_count += 1 ))
  (( match_count == 1 )) || fail 'OLD must occur exactly once in message.txt'
  before_all+=$before
  rest=$after
done
(( match_count == 1 )) || fail 'OLD must occur exactly once in message.txt'
result_hex=$before_all$new_hex$rest

# Make a same-directory temporary file only after all input validation succeeds.
tmp=''
cleanup() {
  if [[ -n "$tmp" ]] && ! rm -f "$tmp"; then
    print -ru2 -- 'could not remove the temporary file'
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if ! tmp=$(mktemp "$root_dir/.message.txt.XXXXXXXX"); then
  fail 'could not create a temporary file in ROOT'
fi
if ! cp -p "$message" "$tmp"; then
  fail 'could not preserve message.txt attributes'
fi
if ! : > "$tmp"; then
  fail 'could not prepare the temporary file'
fi

# Decode hex using zsh's builtin printf; \\xHH emits each original byte verbatim.
escaped=''
hex_index=1
while (( hex_index <= ${#result_hex} )); do
  byte_pair=${result_hex[$hex_index,$((hex_index + 1))]}
  escaped+="\\x${byte_pair}"
  (( hex_index += 2 ))
done
if ! printf '%b' "$escaped" > "$tmp"; then
  fail 'could not write the replacement'
fi
if ! mv -f "$tmp" "$message"; then
  fail 'could not replace message.txt'
fi
tmp=''
exit 0
