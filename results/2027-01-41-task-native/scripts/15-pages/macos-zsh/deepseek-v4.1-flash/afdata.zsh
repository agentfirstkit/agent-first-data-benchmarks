#!/bin/zsh -f

if (( $# < 1 )); then
  exit 1
fi

root="$1"
feed="$root/feed.jsonl"
names="$root/names.json"

afdata validate "$feed" --contract event-stream || exit 1

afdata query --from-events "$feed" \
  --uncounted-events \
  --items /rows \
  --require /active --type boolean \
  --require /name --type nonempty-string \
  --where /active --equals-json true \
  --select /name \
  --nonempty --unique --sort \
  --output-file "$names" --replace || exit 1

exit 0
