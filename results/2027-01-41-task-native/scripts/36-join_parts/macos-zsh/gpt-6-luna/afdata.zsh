#!/bin/zsh

# Concatenate ROOT/first.bin and ROOT/second.bin into ROOT/bundle.bin.

fail() {
  printf '%s\n' "$1" >&2 || exit 1
  exit 1
}

if (( $# != 1 )); then
  fail 'usage: solution.zsh ROOT'
fi

root=$1
if [[ -z "$root" ]]; then
  fail 'ROOT must not be empty'
fi

# Normalize trailing slashes without changing the supplied path semantics.
while [[ "$root" == */ && "$root" != '/' ]]; do
  root=${root%/}
done

# Ensure a relative path cannot be mistaken for a cat option.
if [[ "$root" != /* ]]; then
  root="./$root"
fi

if [[ ! -d "$root" || -L "$root" ]]; then
  fail 'ROOT must be an existing directory, not a symbolic link'
fi

first="$root/first.bin"
second="$root/second.bin"
destination="$root/bundle.bin"

if [[ ! -f "$first" || -L "$first" || ! -r "$first" ]]; then
  fail 'first.bin must be an existing readable regular file, not a symbolic link'
fi
if [[ ! -f "$second" || -L "$second" || ! -r "$second" ]]; then
  fail 'second.bin must be an existing readable regular file, not a symbolic link'
fi
if [[ -e "$destination" || -L "$destination" ]]; then
  fail 'bundle.bin already exists'
fi
if [[ ! -w "$root" ]]; then
  fail 'ROOT is not writable'
fi

# Inputs and destination have all been validated before the output is opened.
if cat "$first" "$second" > "$destination"; then
  exit 0
else
  cat_status=$?
  if ! rm -f "$destination"; then
    printf '%s\n' 'failed to remove incomplete bundle.bin' >&2 || exit 1
  fi
  exit "$cat_status"
fi
