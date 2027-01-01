#!/bin/zsh
emulate -LR zsh
export LC_ALL=C

fail() {
  print -u2 -r -- "$1"
  exit 1
}

if (( $# != 1 )); then
  fail 'usage: solution.zsh ROOT'
fi

root=$1
if [[ ! -d "$root" || -L "$root" ]]; then
  fail 'ROOT must be a directory'
fi
notes="$root/notes"
if [[ ! -d "$notes" || -L "$notes" ]]; then
  fail 'ROOT/notes must be a directory'
fi
index="$root/index.json"
if [[ -e "$index" || -L "$index" ]]; then
  if [[ ! -f "$index" || -L "$index" ]]; then
    fail 'ROOT/index.json must be a regular file if it exists'
  fi
fi

# N suppresses a no-match error; . selects plain regular files, excluding links.
setopt local_options glob_dots null_glob
files=( "$notes"/*.md(N.) )
files=( ${(o)files} )

# Create the replacement beside the destination so the final rename is atomic.
tmp=$(mktemp -- "$root/.index.json.tmp.XXXXXX") || fail 'could not create temporary index'

if ! print -rn -- '[' > "$tmp"; then
  rm -f -- "$tmp" || print -u2 -r -- 'could not remove temporary index'
  fail 'could not write temporary index'
fi

json_escape() {
  local value=$1 ch
  local i
  for (( i = 1; i <= ${#value}; ++i )); do
    ch=${value[i]}
    case $ch in
      ($'\\')
        print -rn -- '\\' >> "$tmp" || return 1
        ;;
      ('"')
        print -rn -- '\"' >> "$tmp" || return 1
        ;;
      ($'\t')
        print -rn -- '\t' >> "$tmp" || return 1
        ;;
      ($'\n')
        print -rn -- '\n' >> "$tmp" || return 1
        ;;
      (*)
        print -rn -- "$ch" >> "$tmp" || return 1
        ;;
    esac
  done
}

first=1
for file in "$files[@]"; do
  name=${file##*/}
  if (( first )); then
    first=0
  else
    print -rn -- ',' >> "$tmp" || {
      rm -f -- "$tmp" || print -u2 -r -- 'could not remove temporary index'
      fail 'could not write temporary index'
    }
  fi
  print -rn -- '"' >> "$tmp" || {
    rm -f -- "$tmp" || print -u2 -r -- 'could not remove temporary index'
    fail 'could not write temporary index'
  }
  json_escape "$name" || {
    rm -f -- "$tmp" || print -u2 -r -- 'could not remove temporary index'
    fail 'could not write temporary index'
  }
  print -rn -- '"' >> "$tmp" || {
    rm -f -- "$tmp" || print -u2 -r -- 'could not remove temporary index'
    fail 'could not write temporary index'
  }
done

print -rn -- $']\n' >> "$tmp" || {
  rm -f -- "$tmp" || print -u2 -r -- 'could not remove temporary index'
  fail 'could not write temporary index'
}

mv -f -- "$tmp" "$index" || {
  rm -f -- "$tmp" || print -u2 -r -- 'could not remove temporary index'
  fail 'could not replace ROOT/index.json'
}
exit 0
