#!/bin/zsh -f

setopt NO_CLOBBER

if (( $# != 1 )); then
  print -u2 -- "solution.zsh: expected exactly one ROOT argument"
  exit 2
fi

root=$1
if [[ -z $root ]]; then
  print -u2 -- "solution.zsh: ROOT must not be empty"
  exit 1
fi
if [[ ! -d $root ]]; then
  print -u2 -- "solution.zsh: ROOT is not a directory"
  exit 1
fi

while [[ $root == */ && $root != / ]]; do
  root=${root%/}
done

if [[ $root == / ]]; then
  input=/input.bin
  dest=/preview.bin
else
  input="$root/input.bin"
  dest="$root/preview.bin"
fi

if [[ -L $input ]]; then
  print -u2 -- "solution.zsh: input.bin must not be a symbolic link"
  exit 1
fi
if [[ ! -e $input ]]; then
  print -u2 -- "solution.zsh: missing input.bin"
  exit 1
fi
if [[ ! -f $input ]]; then
  print -u2 -- "solution.zsh: input.bin is not a regular file"
  exit 1
fi
if [[ ! -r $input ]]; then
  print -u2 -- "solution.zsh: input.bin is not readable"
  exit 1
fi

if [[ -e $dest || -L $dest ]]; then
  print -u2 -- "solution.zsh: destination preview.bin already exists"
  exit 1
fi

if [[ ! -w $root || ! -x $root ]]; then
  print -u2 -- "solution.zsh: ROOT directory is not writable"
  exit 1
fi

: > "$dest"
rc=$?
if (( rc != 0 )); then
  print -u2 -- "solution.zsh: could not create preview.bin"
  exit 1
fi

head -c 17 -- "$input" >> "$dest" 2>/dev/null
rc=$?
if (( rc != 0 )); then
  rm -f -- "$dest"
  cleanup_rc=$?
  if (( cleanup_rc != 0 )); then
    print -u2 -- "solution.zsh: failed to remove incomplete preview.bin"
  else
    print -u2 -- "solution.zsh: failed to read input.bin"
  fi
  exit 1
fi

exit 0
