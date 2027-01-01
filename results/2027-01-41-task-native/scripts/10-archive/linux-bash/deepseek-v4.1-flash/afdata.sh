#!/bin/bash

root="${1-}"
[ -n "$root" ] || exit 1
cd -- "$root" || exit 1

policy="policy.json"

paused=$(afdata read "$policy" /paused --require-type boolean --raw) || exit 1
case "$paused" in
  true) exit 0 ;;
  false) ;;
  *) exit 1 ;;
esac

recursive=$(afdata read "$policy" /recursive --require-type boolean --raw) || exit 1
case "$recursive" in
  true|false) ;;
  *) exit 1 ;;
esac

team_check=$(afdata bool equals "$policy" /scope --equals-text team --raw) || exit 1
case "$team_check" in
  true)
    scope="team"
    ;;
  false)
    public_check=$(afdata bool equals "$policy" /scope --equals-text public --raw) || exit 1
    case "$public_check" in
      true) scope="public" ;;
      *) exit 1 ;;
    esac
    ;;
  *) exit 1 ;;
esac

if [ "$scope" = "public" ]; then
  granted=$(afdata read "consent.json" /granted --require-type boolean --raw) || exit 1
  case "$granted" in
    true) ;;
    *) exit 1 ;;
  esac
fi

[ -d "$scope" ] || exit 1

if [ "$recursive" = "true" ]; then
  afdata file list "$scope" --suffix .md --relative --recursive \
    --output-file "index.json" --replace >/dev/null || exit 1
else
  afdata file list "$scope" --suffix .md --relative \
    --output-file "index.json" --replace >/dev/null || exit 1
fi
exit 0
