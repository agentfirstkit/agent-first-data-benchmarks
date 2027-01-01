#!/bin/zsh -f

# Stage the requested handoff files only after every condition has passed.
if (( $# < 1 )); then
  exit 1
fi

root=$1
if [[ $root != /* ]]; then
  root="$PWD/$root"
fi

request="$root/request.json"

# Validate the request as an object, then inspect only the required field.
afdata read "$request" "" --require-type object --raw >/dev/null || exit 1
send=$(afdata read "$request" /send --require-type boolean --raw) || exit 1

# A false request is a successful no-op; do not inspect any other path.
if [[ $send == false ]]; then
  exit 0
fi
[[ $send == true ]] || exit 1

afdata read "$request" /lane --require-type string --raw >/dev/null || exit 1
is_fast=$(afdata bool equals "$request" /lane --equals-json '"fast"' --raw) || exit 1
if [[ $is_fast == true ]]; then
  lane=fast
else
  is_slow=$(afdata bool equals "$request" /lane --equals-json '"slow"' --raw) || exit 1
  [[ $is_slow == true ]] || exit 1
  lane=slow
fi

if [[ $lane == fast ]]; then
  approval="$root/approval.json"
  afdata read "$approval" "" --require-type object --raw >/dev/null || exit 1
  approved=$(afdata read "$approval" /approved --require-type boolean --raw) || exit 1
  [[ $approved == true ]] || exit 1
fi

selected="$root/$lane"
[[ -d $selected ]] || exit 1
info="$selected/info.json"
afdata read "$info" "" --require-type object --raw >/dev/null || exit 1
ready=$(afdata read "$info" /ready --require-type boolean --raw) || exit 1
[[ $ready == true ]] || exit 1

payload="$selected/payload.bin"
receipt="$selected/receipt.txt"
out="$root/out"
[[ -f $payload ]] || exit 1
[[ -f $receipt ]] || exit 1
[[ -d $out ]] || exit 1

payload_dst="$out/payload.bin"
receipt_dst="$out/receipt.txt"
[[ ! -e $payload_dst && ! -L $payload_dst ]] || exit 1
[[ ! -e $receipt_dst && ! -L $receipt_dst ]] || exit 1

# Both destinations are known to be absent, and both source files are regular.
afdata file copy "$payload" "$payload_dst" || exit 1
afdata file copy "$receipt" "$receipt_dst" || exit 1
exit 0
