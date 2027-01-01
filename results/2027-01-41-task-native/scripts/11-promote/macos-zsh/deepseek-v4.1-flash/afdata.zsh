#!/bin/zsh -f
emulate -L zsh

if (( $# != 1 )); then
  exit 1
fi

root=$1
if [[ -z "$root" ]]; then
  exit 1
fi

clean=$root
while [[ "$clean" == */ && "$clean" != / ]]; do
  clean=${clean%/}
done

if [[ ! -d "$clean" || -L "$clean" ]]; then
  exit 1
fi

if [[ "$clean" == / ]]; then
  ticket=/ticket.json
else
  ticket="$clean/ticket.json"
fi
if [[ "$ticket" != /* ]]; then
  ticket="./$ticket"
fi

if [[ ! -f "$ticket" || -L "$ticket" ]]; then
  exit 1
fi

afdata edit "$ticket" \
  --expect /approved --equals-json true \
  --expect /state --equals-text ready \
  --set /state --text active \
  --add /history --text active \
  --unset /draft >/dev/null
rc=$?
if (( rc != 0 )); then
  exit 1
fi

exit 0
