#!/bin/zsh -f

if [ "$#" -lt 1 ]; then
  exit 1
fi

root=$1

fail() {
  exit 1
}

req="${root}/request.json"

req_type=$(afdata type "$req" --raw 2>/dev/null) || fail
[ "$req_type" = object ] || fail

send=$(afdata bool equals "$req" /send --equals-json true --raw 2>/dev/null) || fail
if [ "$send" = false ]; then
  exit 0
fi
[ "$send" = true ] || fail

lane_fast=$(afdata bool equals "$req" /lane --equals-text fast --raw 2>/dev/null) || fail
if [ "$lane_fast" = true ]; then
  lane=fast
else
  lane_slow=$(afdata bool equals "$req" /lane --equals-text slow --raw 2>/dev/null) || fail
  [ "$lane_slow" = true ] || fail
  lane=slow
fi

if [ "$lane" = fast ]; then
  approval="${root}/approval.json"
  approval_type=$(afdata type "$approval" --raw 2>/dev/null) || fail
  [ "$approval_type" = object ] || fail

  approved=$(afdata bool equals "$approval" /approved --equals-json true --raw 2>/dev/null) || fail
  [ "$approved" = true ] || fail
fi

dir="${root}/${lane}"
info="${dir}/info.json"

info_type=$(afdata type "$info" --raw 2>/dev/null) || fail
[ "$info_type" = object ] || fail

ready=$(afdata bool equals "$info" /ready --equals-json true --raw 2>/dev/null) || fail
[ "$ready" = true ] || fail

manifest='["payload.bin","receipt.txt"]'
if ! printf '%s' "$manifest" | afdata file stage \
  --destination "${root}/out" \
  --files - \
  --root "$dir" \
  --leaf-only >/dev/null 2>&1; then
  exit 1
fi

exit 0
