#!/bin/zsh -f

if (( $# != 1 )); then
  print -u2 -r -- "usage: solution.zsh ROOT"
  exit 1
fi

root=$1
if [[ -z $root ]]; then
  print -u2 -r -- "ROOT must be nonempty"
  exit 1
fi

settings="$root/settings.json"
jobs="$root/jobs"
report="$root/failed.json"
if [[ $root == -* ]]; then
  settings="./$settings"
  jobs="./$jobs"
  report="./$report"
fi

if ! enabled=$(afdata read "$settings" /enabled --require-type boolean --raw); then
  exit 1
fi

case "$enabled" in
  false)
    exit 0
    ;;
  true)
    ;;
  *)
    print -u2 -r -- "settings.json enabled must be a boolean"
    exit 1
    ;;
esac

if ! afdata query --directory "$jobs" --suffix .json \
  --require /failed --type boolean \
  --require /name --type nonempty-string \
  --where /failed --equals-json true \
  --select /name --sort \
  --output-file "$report" --replace >/dev/null; then
  exit 1
fi

exit 0
