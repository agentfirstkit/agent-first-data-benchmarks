#!/bin/zsh

if (( $# < 1 )); then
  exit 1
fi

root_arg=$1
if [[ -z $root_arg ]]; then
  exit 1
fi

case $root_arg in
  /*) root_path=$root_arg ;;
  *)  root_path="./$root_arg" ;;
esac

worker="$root_path/worker.json"

if [[ ! -d $root_path ]]; then
  exit 1
fi
if [[ ! -f $worker ]]; then
  exit 1
fi

active=$(afdata read "$worker" /active --raw --require-type boolean 2>/dev/null)
rc=$?
if (( rc != 0 )); then
  exit 1
fi

if [[ $active == 'false' ]]; then
  exit 0
fi
if [[ $active != 'true' ]]; then
  exit 1
fi

attempts=$(afdata read "$worker" /attempts --raw --require-type integer 2>/dev/null)
rc=$?
if (( rc != 0 )); then
  exit 1
fi

if [[ $attempts == '6' ]]; then
  exit 0
fi

afdata set "$worker" /attempts --json 6 >/dev/null 2>&1
rc=$?
if (( rc != 0 )); then
  exit 1
fi

exit 0
