#!/bin/bash

if [ "$#" -ne 1 ]; then
  exit 1
fi

root=$1
if [ -z "$root" ]; then
  exit 1
fi

(
  cd -- "$root" || exit 1
  if [ ! -d src ]; then
    exit 1
  fi
  afdata query \
    --directory=src \
    --recursive \
    --name=pyproject.toml \
    --require=/project/name \
    --type=nonempty-string \
    --select=/project/name \
    --sort \
    --max-input-bytes=1073741824 \
    --to=json \
    --output-file=names.json \
    --replace
) >/dev/null
status=$?
if [ "$status" -ne 0 ]; then
  exit "$status"
fi
exit 0
