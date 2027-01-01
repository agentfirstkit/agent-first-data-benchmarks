#!/bin/zsh

# Rebuild ROOT/index.json from the selected archive directory.

if (( $# < 1 )) || [[ -z "$1" ]]; then
  print -u2 -r -- 'usage: solution.zsh ROOT [ARGS...]'
  exit 1
fi

root=$1
if [[ $root != /* ]]; then
  root="$PWD/$root"
fi
if [[ ! -d "$root" ]]; then
  print -u2 -r -- 'ROOT must be an existing directory'
  exit 1
fi

policy="$root/policy.json"
index="$root/index.json"

# Reading the required field through afdata validates JSON syntax and its type.
if ! paused=$(afdata read "$policy" /paused --raw --require-type boolean); then
  exit 1
fi
if [[ $paused == true ]]; then
  exit 0
fi

if ! recursive=$(afdata read "$policy" /recursive --raw --require-type boolean); then
  exit 1
fi
if ! scope_type=$(afdata type "$policy" /scope --raw); then
  exit 1
fi
if [[ $scope_type != string ]]; then
  print -u2 -r -- 'policy scope must be a string'
  exit 1
fi
if ! is_team=$(afdata bool equals "$policy" /scope --equals-text team --raw); then
  exit 1
fi

if [[ $is_team == true ]]; then
  selected="$root/team"
else
  if ! is_public=$(afdata bool equals "$policy" /scope --equals-text public --raw); then
    exit 1
  fi
  if [[ $is_public != true ]]; then
    print -u2 -r -- 'invalid policy scope'
    exit 1
  fi
  consent="$root/consent.json"
  if ! granted=$(afdata read "$consent" /granted --raw --require-type boolean); then
    exit 1
  fi
  if [[ $granted != true ]]; then
    print -u2 -r -- 'public indexing requires consent'
    exit 1
  fi
  selected="$root/public"
fi

if [[ ! -d "$selected" ]]; then
  print -u2 -r -- 'selected archive directory does not exist'
  exit 1
fi

# Do not let an unusable destination cause an unintended move into a directory
# or through a symbolic link.
if [[ -e "$index" || -L "$index" ]]; then
  if [[ ! -f "$index" || -L "$index" ]]; then
    print -u2 -r -- 'index.json must be a regular file when it already exists'
    exit 1
  fi
fi

if [[ $recursive == true ]]; then
  if ! published=$(afdata file list "$selected" --relative --suffix .md --recursive --to json --output-file "$index" --replace --under "$root"); then
    exit 1
  fi
else
  if ! published=$(afdata file list "$selected" --relative --suffix .md --to json --output-file "$index" --replace --under "$root"); then
    exit 1
  fi
fi

exit 0
