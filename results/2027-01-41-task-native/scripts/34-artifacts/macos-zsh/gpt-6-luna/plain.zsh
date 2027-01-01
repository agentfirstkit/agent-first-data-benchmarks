#!/bin/zsh

emulate -R zsh
setopt CASE_MATCH

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# != 1 )); then
  fail 'usage: solution.zsh ROOT'
fi

cd -- "$1" 2>/dev/null
cd_status=$?
if (( cd_status != 0 )); then
  fail 'ROOT is not an accessible directory'
fi

if [[ ! -d build || -L build ]]; then
  fail 'build must be an existing directory'
fi
if [[ ! -d stage || -L stage ]]; then
  fail 'stage must be an existing directory'
fi

# D includes hidden entries and directories; . selects regular files only.
files=( build/**/*.zip(.ND) )
if (( ${#files[@]} != 2 )); then
  fail "expected exactly two regular .zip files under build; found ${#files[@]}"
fi

bases=()
destinations=()
for file in "${files[@]}"; do
  if [[ -L "$file" || ! -f "$file" ]]; then
    fail 'a selected input is not a regular, non-link file'
  fi
  base="${file:t}"
  for existing_base in "${bases[@]}"; do
    if [[ "$base" == "$existing_base" ]]; then
      fail "duplicate input basename: $base"
    fi
  done
  destination="stage/$base"
  if [[ -e "$destination" || -L "$destination" ]]; then
    fail "destination already exists: $destination"
  fi
  bases+=( "$base" )
  destinations+=( "$destination" )
done

for index in 1 2; do
  cp -- "${files[$index]}" "${destinations[$index]}"
  copy_status=$?
  if (( copy_status != 0 )); then
    cleanup_failed=0
    for destination in "${destinations[@]}"; do
      if [[ -e "$destination" || -L "$destination" ]]; then
        rm -f -- "$destination"
        remove_status=$?
        if (( remove_status != 0 )); then
          cleanup_failed=1
        fi
      fi
    done
    if (( cleanup_failed != 0 )); then
      fail 'copy failed and rollback could not remove every created destination'
    fi
    fail 'copy failed; created destinations were removed'
  fi
done

exit 0
