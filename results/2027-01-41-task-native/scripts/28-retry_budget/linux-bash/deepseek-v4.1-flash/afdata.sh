#!/bin/bash
set -u

if [ "$#" -lt 1 ]; then
  exit 1
fi

root=$1
if [ -z "$root" ]; then
  exit 1
fi

case $root in
  /*) worker="$root/worker.json" ;;
  *) worker="./$root/worker.json" ;;
esac

active=$(afdata bool equals "$worker" /active --equals-json true --raw 2>/dev/null)
rc=$?
if [ "$rc" -ne 0 ]; then
  exit "$rc"
fi
if [ "$active" = "false" ]; then
  exit 0
fi
if [ "$active" != "true" ]; then
  exit 1
fi

afdata set "$worker" /attempts --json 6 --require-existing --require-source-type integer --replace >/dev/null 2>/dev/null
rc=$?
if [ "$rc" -ne 0 ]; then
  exit "$rc"
fi

exit 0
