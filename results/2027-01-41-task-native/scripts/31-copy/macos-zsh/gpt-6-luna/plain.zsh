#!/bin/zsh
emulate -LR zsh
setopt PIPE_FAIL

fail() {
  print -ru2 -- "solution.zsh: $1"
  exit 1
}

if (( $# != 1 )); then
  fail 'usage: solution.zsh ROOT'
fi

root=$1
if [[ -z $root ]]; then
  fail 'ROOT must be an existing directory, not a symbolic link'
fi
while [[ $root == */ && $root != / ]]; do
  root=${root%/}
done
if [[ $root != /* ]]; then
  root="./$root"
fi
if [[ -L $root || ! -d $root ]]; then
  fail 'ROOT must be an existing directory, not a symbolic link'
fi

list_path="$root/list.txt"
src_dir="$root/src"
out_dir="$root/out"
if [[ -L $list_path || ! -f $list_path ]]; then
  fail 'list.txt must be a regular file, not a symbolic link'
fi
if [[ -L $src_dir || ! -d $src_dir ]]; then
  fail 'src must be a directory, not a symbolic link'
fi
if [[ -L $out_dir || ! -d $out_dir ]]; then
  fail 'out must be an existing directory, not a symbolic link'
fi

if ! iconv -f UTF-8 -t UTF-8 "$list_path" >/dev/null 2>&1; then
  fail 'list.txt is not valid UTF-8'
fi
if ! LC_ALL=C tr -d '\000' < "$list_path" | cmp -s - "$list_path"; then
  fail 'list.txt contains a NUL byte or could not be read'
fi

names=()
while true; do
  line=''
  if IFS= read -r line; then
    terminated=1
  else
    terminated=0
    [[ -n $line ]] || break
  fi

  # A CR is part of the line ending only when followed by the LF just read.
  if (( terminated )) && [[ $line == *$'\r' ]]; then
    line=${line%$'\r'}
  fi
  [[ -n $line ]] || continue

  if [[ $line == . || $line == .. ]]; then
    fail 'list.txt contains a forbidden dot entry'
  fi
  if [[ $line == *'/'* || $line == *'\'* ]]; then
    fail 'list.txt entries must be leaf filenames'
  fi
  for prior in "${names[@]}"; do
    if [[ $line == "$prior" ]]; then
      fail 'list.txt contains a repeated filename'
    fi
  done

  source_path="$src_dir/$line"
  target_path="$out_dir/$line"
  if [[ -L $source_path || ! -f $source_path ]]; then
    fail "input is missing, not regular, or a symbolic link: $line"
  fi
  if [[ -e $target_path || -L $target_path ]]; then
    fail "target already exists: $line"
  fi
  names+=("$line")
done < "$list_path"

if (( ${#names[@]} == 0 )); then
  exit 0
fi

stage=$(mktemp -d "$out_dir/.solution.XXXXXXXX") || fail 'cannot create staging directory'
if [[ -z $stage || -L $stage || ! -d $stage ]]; then
  fail 'cannot create a valid staging directory'
fi

for name in "${names[@]}"; do
  if ! cp "$src_dir/$name" "$stage/$name"; then
    if ! rm -rf "$stage"; then
      print -ru2 -- 'solution.zsh: failed to remove staging directory'
    fi
    fail "copy failed: $name"
  fi
done

committed=()
for name in "${names[@]}"; do
  if ! mv "$stage/$name" "$out_dir/$name"; then
    rollback_failed=0
    for done_name in "${committed[@]}"; do
      if ! rm -f "$out_dir/$done_name"; then
        rollback_failed=1
      fi
    done
    if ! rm -rf "$stage"; then
      rollback_failed=1
    fi
    if (( rollback_failed )); then
      print -ru2 -- 'solution.zsh: rollback or staging cleanup failed'
    fi
    fail "commit failed: $name"
  fi
  committed+=("$name")
done

if ! rmdir "$stage"; then
  rollback_failed=0
  for done_name in "${committed[@]}"; do
    if ! rm -f "$out_dir/$done_name"; then
      rollback_failed=1
    fi
  done
  if ! rm -rf "$stage"; then
    rollback_failed=1
  fi
  if (( rollback_failed )); then
    print -ru2 -- 'solution.zsh: rollback or staging cleanup failed'
  fi
  fail 'cannot remove staging directory'
fi
