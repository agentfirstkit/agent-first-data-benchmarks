#!/bin/bash

# Stage a validated handoff pair under ROOT/out.
if (( $# < 1 )); then
    exit 1
fi
root=$1

if [[ ! -d "$root" ]]; then
    exit 1
fi

request=$root/request.json
if [[ ! -f "$request" || -L "$request" ]]; then
    exit 1
fi

# Validate the document shape and the required typed field before branching.
afdata read "$request" '' --require-type object --raw >/dev/null || exit 1
send=$(afdata read "$request" /send --require-type boolean --raw) || exit 1
if [[ $send == false ]]; then
    exit 0
fi
if [[ $send != true ]]; then
    exit 1
fi
[[ -d "$root/out" ]] || exit 1

# A sent request must select exactly one supported lane.
afdata read "$request" /lane --require-type string --raw >/dev/null || exit 1
fast=$(afdata bool equals "$request" /lane --equals-text fast --raw) || exit 1
if [[ $fast == true ]]; then
    lane=fast
else
    slow=$(afdata bool equals "$request" /lane --equals-text slow --raw) || exit 1
    [[ $slow == true ]] || exit 1
    lane=slow
fi

if [[ $lane == fast ]]; then
    approval=$root/approval.json
    [[ -f "$approval" && ! -L "$approval" ]] || exit 1
    afdata read "$approval" '' --require-type object --raw >/dev/null || exit 1
    approved=$(afdata read "$approval" /approved --require-type boolean --raw) || exit 1
    [[ $approved == true ]] || exit 1
fi

selected=$root/$lane
info=$selected/info.json
[[ -f "$info" && ! -L "$info" ]] || exit 1
afdata read "$info" '' --require-type object --raw >/dev/null || exit 1
ready=$(afdata read "$info" /ready --require-type boolean --raw) || exit 1
[[ $ready == true ]] || exit 1

payload=$selected/payload.bin
receipt=$selected/receipt.txt
[[ -f "$payload" && ! -L "$payload" ]] || exit 1
[[ -f "$receipt" && ! -L "$receipt" ]] || exit 1
[[ -r "$payload" && -r "$receipt" ]] || exit 1

out=$root/out
[[ -w "$out" ]] || exit 1
[[ ! -e "$out/payload.bin" && ! -L "$out/payload.bin" ]] || exit 1
[[ ! -e "$out/receipt.txt" && ! -L "$out/receipt.txt" ]] || exit 1

# All validation and destination checks are complete; publish both exact byte copies.
afdata file copy "$payload" "$out/payload.bin" >/dev/null || exit 1
afdata file copy "$receipt" "$out/receipt.txt" >/dev/null || exit 1
exit 0
