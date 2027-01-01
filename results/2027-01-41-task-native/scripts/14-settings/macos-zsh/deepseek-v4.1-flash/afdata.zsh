#!/bin/zsh -f

if (( $# != 1 )); then
  exit 1
fi

root=$1
if [[ -z "$root" || ! -d "$root" ]]; then
  exit 1
fi

case "$root" in
  /*) settings="${root}/settings.json" ;;
  *) settings="./${root}/settings.json" ;;
esac

if [[ -L "$settings" || ! -f "$settings" ]]; then
  exit 1
fi

afdata set "$settings" /sync/enabled --require-existing --require-type boolean --json true
