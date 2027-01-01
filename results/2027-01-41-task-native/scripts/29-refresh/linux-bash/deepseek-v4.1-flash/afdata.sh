#!/bin/bash

if [ "$#" -lt 1 ]; then
    exit 1
fi

cd -- "$1" || exit 1
root=$(pwd -P) || exit 1

enabled=$(afdata read "$root/settings.json" /enabled --require-type boolean --raw) || exit 1
case "$enabled" in
    false)
        exit 0
        ;;
    true)
        ;;
    *)
        exit 1
        ;;
esac

afdata query \
    --directory "$root/jobs" \
    --suffix .json \
    --require /failed --type boolean \
    --require /name --type nonempty-string \
    --where /failed --equals-json true \
    --select /name \
    --sort \
    --output-file "$root/failed.json" \
    --replace >/dev/null || exit 1

exit 0
