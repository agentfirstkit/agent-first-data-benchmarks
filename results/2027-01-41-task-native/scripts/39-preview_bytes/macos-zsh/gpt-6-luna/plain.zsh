#!/bin/zsh
emulate -LR zsh

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# != 1 )); then
  fail 'expected exactly one ROOT argument'
fi

root=$1
if [[ -z $root || ! -d $root ]]; then
  fail 'ROOT must be an existing directory'
fi

source_path="$root/input.bin"
destination_path="$root/preview.bin"

if [[ ! -f $source_path ]]; then
  fail 'input.bin must be an existing regular file'
fi
if [[ -e $destination_path || -L $destination_path ]]; then
  fail 'preview.bin already exists'
fi

# Open the input before creating the destination so that open/permission
# failures cannot leave an output behind.
if ! exec {input_fd}< "$source_path"; then
  fail 'cannot open input.bin'
fi

setopt NO_CLOBBER
if head -c 17 <&$input_fd > "$destination_path"; then
  exit 0
else
  command_status=$?
  # The destination was absent during validation and noclobber prevents
  # overwriting anything; remove only the file created by the failed command.
  if [[ -e $destination_path && ! -L $destination_path ]]; then
    rm -f -- "$destination_path"
  fi
  exit $command_status
fi
