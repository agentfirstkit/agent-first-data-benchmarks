#!/bin/zsh

if [ "$#" -ne 1 ]; then
  exit 1
fi

root=$1
queue="$root/queue.json"
loads="$root/loads.json"

state_json=$(afdata read "$queue" /state --require-type string --raw) || exit 1
case "$state_json" in
  '"closed"')
    exit 0
    ;;
  '"open"')
    old_state=open
    ;;
  '"full"')
    old_state=full
    ;;
  *)
    exit 1
    ;;
esac

left=$(afdata read "$loads" /left --require-type integer --raw) || exit 1
right=$(afdata read "$loads" /right --require-type integer --raw) || exit 1
limit=$(afdata read "$loads" /limit --require-type integer --raw) || exit 1

for name in left right limit; do
  in_range=$(afdata bool compare "$loads" "/$name" --gte 0 --lte 9999 --raw) || exit 1
  if [ "$in_range" != true ]; then
    exit 1
  fi
done

case "$left" in
  ''|*[!0-9]*) exit 1 ;;
esac
case "$right" in
  ''|*[!0-9]*) exit 1 ;;
esac
case "$limit" in
  ''|*[!0-9]*) exit 1 ;;
esac

if (( left + right >= limit )); then
  new_state=full
else
  new_state=open
fi

if [ "$new_state" = "$old_state" ]; then
  exit 0
fi

afdata set "$queue" /state --text "$new_state" --expect /state --equals-text "$old_state" >/dev/null || exit 1
exit 0
