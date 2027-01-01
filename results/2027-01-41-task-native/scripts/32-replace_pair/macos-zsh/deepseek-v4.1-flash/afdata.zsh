#!/bin/zsh -f

if (( $# != 3 )); then
  exit 1
fi

root=$1
old=$2
new=$3

if [[ -z $old ]]; then
  exit 1
fi

if [[ $old == *$'\n'* || $old == *$'\r'* || $new == *$'\n'* || $new == *$'\r'* ]]; then
  exit 1
fi

if [[ -z $root || ! -d $root || -L $root ]]; then
  exit 1
fi

if [[ $root == / ]]; then
  notice=/notice.txt
else
  notice=${root%/}/notice.txt
fi

if [[ $notice != /* && $notice == -* ]]; then
  notice="./$notice"
fi

if [[ ! -f $notice || -L $notice ]]; then
  exit 1
fi

if ! afdata text find "$notice" --text="$old" --count 2 >/dev/null; then
  exit 1
fi

if ! afdata text replace "$notice" --old="$old" --new="$new" --count 2 >/dev/null; then
  exit 1
fi

exit 0
