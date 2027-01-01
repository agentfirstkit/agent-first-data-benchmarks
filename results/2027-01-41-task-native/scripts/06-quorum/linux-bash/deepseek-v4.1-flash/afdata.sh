#!/usr/bin/env bash
set -u

if [ "$#" -lt 1 ]; then
  exit 1
fi

root=$1
case $root in
  /*) base=$root ;;
  '') exit 1 ;;
  *) base=./$root ;;
esac

state=$base/state.json

frozen=$(afdata read "$state" /frozen --require-type boolean --raw --to text) || exit 1
case $frozen in
  true) exit 0 ;;
  false) ;;
  *) exit 1 ;;
esac

approvals=0
veto_seen=0

for name in a b c; do
  vote_file=$base/$name.json
  approve=$(afdata read "$vote_file" /approve --require-type boolean --raw --to text) || exit 1
  veto=$(afdata read "$vote_file" /veto --require-type boolean --raw --to text) || exit 1
  if [ "$approve" = true ]; then
    approvals=$((approvals + 1))
  fi
  if [ "$veto" = true ]; then
    veto_seen=1
  fi
done

if [ "$veto_seen" -eq 1 ]; then
  exit 1
fi

if [ "$approvals" -lt 2 ]; then
  exit 0
fi

afdata read "$state" /channel --require-type string --raw >/dev/null || exit 1
afdata set "$state" /channel --text stable --require-existing --require-type string >/dev/null || exit 1
exit 0
