#!/bin/zsh -f

root=$1
state="${root}/state.json"

frozen=$(afdata read "$state" /frozen --require-type boolean --raw --to text) || exit 1
if [[ "$frozen" == "true" ]]; then
  exit 0
fi
if [[ "$frozen" != "false" ]]; then
  exit 1
fi

approvals=0
veto_any=0

for name in a b c; do
  vote_file="${root}/${name}.json"
  approve=$(afdata read "$vote_file" /approve --require-type boolean --raw --to text) || exit 1
  veto=$(afdata read "$vote_file" /veto --require-type boolean --raw --to text) || exit 1

  case "$approve" in
    true) approvals=$((approvals + 1)) ;;
    false) ;;
    *) exit 1 ;;
  esac

  case "$veto" in
    true) veto_any=1 ;;
    false) ;;
    *) exit 1 ;;
  esac
done

if (( veto_any )); then
  exit 1
fi

if (( approvals < 2 )); then
  exit 0
fi

channel_type=$(afdata type "$state" /channel --raw) || exit 1
if [[ "$channel_type" != "string" ]]; then
  exit 1
fi

afdata set "$state" /channel --text stable --require-existing --require-source-type string >/dev/null || exit 1

exit 0
