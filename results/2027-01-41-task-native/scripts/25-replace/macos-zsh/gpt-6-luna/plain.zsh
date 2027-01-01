#!/bin/zsh
# Replace exactly one byte-for-byte UTF-8 occurrence in ROOT/notes.txt.

setopt pipefail

cleanup() {
  if [[ -n "$work_dir" && -d "$work_dir" ]]; then
    /bin/rm -f "$work_dir/new"
    /bin/rmdir "$work_dir"
  fi
}

work_dir=''
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

fail() {
  print -u2 -r -- "solution.zsh: $1"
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

case "$root" in
  /*) ;;
  *) root="./$root" ;;
esac

[[ -d "$root" && ! -L "$root" ]] || fail 'ROOT must be a directory (not a symbolic link)'
notes="$root/notes.txt"
[[ -f "$notes" && ! -L "$notes" ]] || fail 'notes.txt must be a regular file (not a symbolic link)'

# Validate all text before creating anything. iconv rejects malformed UTF-8.
if ! /usr/bin/iconv -f UTF-8 -t UTF-8 "$notes" >/dev/null; then
  fail 'notes.txt is not valid UTF-8'
fi
if ! printf '%s' "$old" | /usr/bin/iconv -f UTF-8 -t UTF-8 >/dev/null; then
  fail 'OLD is not valid UTF-8'
fi
if ! printf '%s' "$new" | /usr/bin/iconv -f UTF-8 -t UTF-8 >/dev/null; then
  fail 'NEW is not valid UTF-8'
fi

file_hex=$(/usr/bin/od -An -v -t x1 "$notes")
[[ $? -eq 0 ]] || fail 'could not read notes.txt'
file_hex=${file_hex//[[:space:]]/}
old_hex=$(printf '%s' "$old" | /usr/bin/od -An -v -t x1)
[[ $? -eq 0 ]] || fail 'could not encode OLD'
old_hex=${old_hex//[[:space:]]/}
new_hex=$(printf '%s' "$new" | /usr/bin/od -An -v -t x1)
[[ $? -eq 0 ]] || fail 'could not encode NEW'
new_hex=${new_hex//[[:space:]]/}

# Scan every byte offset, so overlapping matches are counted too.
match_count=0
match_start=0
old_hex_len=${#old_hex}
file_hex_len=${#file_hex}
for (( pos = 1; pos + old_hex_len - 1 <= file_hex_len; pos += 2 )); do
  end=$(( pos + old_hex_len - 1 ))
  if [[ "${file_hex[$pos,$end]}" == "$old_hex" ]]; then
    (( match_count += 1 ))
    match_start=$pos
    if (( match_count > 1 )); then
      fail 'OLD occurs more than once in notes.txt'
    fi
  fi
done
(( match_count == 1 )) || fail 'OLD was not found in notes.txt'

before_end=$(( match_start - 1 ))
after_start=$(( match_start + old_hex_len ))
result_hex="${file_hex[1,$before_end]}${new_hex}${file_hex[$after_start,-1]}"

# Record ordinary permission bits so the replacement retains the file mode.
mode_line=$(/bin/ls -ld "$notes")
[[ $? -eq 0 ]] || fail 'could not read notes.txt permissions'
mode_string=${mode_line[1,10]}
permissions=0
[[ ${mode_string[2]} == r ]] && (( permissions |= 8#400 ))
[[ ${mode_string[3]} == w ]] && (( permissions |= 8#200 ))
case "${mode_string[4]}" in x|s|S) (( permissions |= 8#100 )) ;; esac
case "${mode_string[4]}" in s|S) (( permissions |= 8#4000 )) ;; esac
[[ ${mode_string[5]} == r ]] && (( permissions |= 8#040 ))
[[ ${mode_string[6]} == w ]] && (( permissions |= 8#020 ))
case "${mode_string[7]}" in x|s|S) (( permissions |= 8#010 )) ;; esac
case "${mode_string[7]}" in s|S) (( permissions |= 8#2000 )) ;; esac
[[ ${mode_string[8]} == r ]] && (( permissions |= 8#004 ))
[[ ${mode_string[9]} == w ]] && (( permissions |= 8#002 ))
case "${mode_string[10]}" in x|t|T) (( permissions |= 8#001 )) ;; esac
case "${mode_string[10]}" in t|T) (( permissions |= 8#1000 )) ;; esac

# mktemp creates an exclusive private directory without overwriting any path.
work_dir=$(/usr/bin/mktemp -d "$root/.solution.zsh.XXXXXXXX")
[[ $? -eq 0 && -n "$work_dir" ]] || fail 'could not create a temporary workspace'

# Write the fully prepared result only to the temporary file.
escaped=''
for (( pos = 1; pos <= ${#result_hex}; pos += 2 )); do
  escaped+="\\x${result_hex[$pos,$((pos + 1))]}"
done
printf '%b' "$escaped" > "$work_dir/new"
[[ $? -eq 0 ]] || fail 'could not write replacement file'
mode=$(printf '%04o' "$permissions")
[[ $? -eq 0 ]] || fail 'could not format notes.txt permissions'
/bin/chmod "$mode" "$work_dir/new"
[[ $? -eq 0 ]] || fail 'could not set replacement file permissions'

/bin/mv -f "$work_dir/new" "$notes"
[[ $? -eq 0 ]] || fail 'could not replace notes.txt'
/bin/rmdir "$work_dir"
[[ $? -eq 0 ]] || fail 'could not remove temporary workspace'
work_dir=''
exit 0
