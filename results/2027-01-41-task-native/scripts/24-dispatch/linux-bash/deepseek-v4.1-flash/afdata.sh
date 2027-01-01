#!/bin/bash
set -u

if [ "$#" -lt 1 ]; then
    exit 1
fi

root=$1
if [ -z "$root" ]; then
    exit 1
fi
case "$root" in
    /*) ;;
    *) root="./$root" ;;
esac

gate="$root/gate.jsonl"
groups="$root/groups.json"
route="$root/route.json"

afdata validate "$gate" --input-format jsonl --contract event-stream >/dev/null || exit 1

afdata query "$gate" --input-format jsonl \
    --where /kind --equals-text result \
    --select /kind --require-count 1 --raw >/dev/null || exit 1

afdata query "$gate" --input-format jsonl \
    --where /kind --equals-text data \
    --select /kind --require-count 0 --raw >/dev/null || exit 1

afdata query --from-events "$gate" --result \
    --where /ready --equals-json true \
    --require-count 1 --raw >/dev/null || exit 1

afdata query "$groups" \
    --items /members \
    --where /enabled --equals-json true \
    --require /primary --type boolean \
    --require /name --type nonempty-string \
    --where /primary --equals-json true \
    --select /name \
    --unique --sort \
    --require-count 2 \
    --output-file "$route" --replace --under "$root" >/dev/null || exit 1
