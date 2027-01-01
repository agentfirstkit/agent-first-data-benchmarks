#!/bin/bash

if (( $# < 1 )); then
  exit 1
fi
if ! cd -- "$1"; then
  exit 1
fi

if [[ ! -f settings.json || -L settings.json ]]; then
  exit 1
fi
if ! enabled=$(afdata read settings.json /enabled --require-type boolean --raw); then
  exit 1
fi
if [[ $enabled == false ]]; then
  exit 0
fi
if [[ $enabled != true ]]; then
  exit 1
fi

if [[ ! -d jobs || -L jobs ]]; then
  exit 1
fi
if [[ -e failed.json || -L failed.json ]]; then
  if [[ ! -f failed.json || -L failed.json ]]; then
    exit 1
  fi
fi

list_tmp=
out_tmp=
cleanup() {
  if [[ -n $list_tmp ]]; then
    rm -f -- "$list_tmp" || :
  fi
  if [[ -n $out_tmp ]]; then
    rm -f -- "$out_tmp" || :
  fi
}
trap cleanup EXIT

if ! list_tmp=$(mktemp -- .failed-report.list.XXXXXXXXXX); then
  exit 1
fi
if ! out_tmp=$(mktemp -- .failed-report.out.XXXXXXXXXX); then
  exit 1
fi

if ! afdata file list jobs --relative --suffix .json --to json --raw > "$list_tmp"; then
  exit 1
fi
if ! afdata query --files "$list_tmp" --root jobs \
  --require /failed --type boolean \
  --require /name --type nonempty-string \
  --where /failed --equals-json true \
  --select /name --sort --raw > "$out_tmp"; then
  exit 1
fi
if ! rm -f -- "$list_tmp"; then
  exit 1
fi
list_tmp=

if ! mv -f -- "$out_tmp" failed.json; then
  exit 1
fi
out_tmp=
exit 0
