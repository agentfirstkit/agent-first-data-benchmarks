#!/bin/zsh -f

emulate -L zsh
setopt no_unset

if (( $# != 1 )); then
  exit 1
fi

root=$1
if [[ -z $root || -L $root || ! -d $root ]]; then
  exit 1
fi

context_file="${root}/context.json"
if [[ -L $context_file || ! -f $context_file ]]; then
  exit 1
fi

answer=$(afdata bool equals "$context_file" /profile --equals-text hold --raw) || exit 1
if [[ $answer == true ]]; then
  exit 0
fi
if [[ $answer != false ]]; then
  exit 1
fi

answer=$(afdata bool equals "$context_file" /profile --equals-text home --raw) || exit 1
if [[ $answer == true ]]; then
  target=local
elif [[ $answer == false ]]; then
  answer=$(afdata bool equals "$context_file" /profile --equals-text away --raw) || exit 1
  if [[ $answer == true ]]; then
    target=edge
  elif [[ $answer == false ]]; then
    exit 1
  else
    exit 1
  fi
else
  exit 1
fi

client_file="${root}/client.json"
if [[ -L $client_file || ! -f $client_file ]]; then
  exit 1
fi

answer=$(afdata bool equals "$client_file" /network/zone --equals-text "$target" --raw) || exit 1
if [[ $answer == true ]]; then
  exit 0
fi
if [[ $answer != false ]]; then
  exit 1
fi

afdata set "$client_file" /network/zone --text "$target" --require-existing --require-type string >/dev/null || exit 1
exit 0
