#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Promotes ROOT/ticket.json from ready to active and appends "active" to history.
# Every check runs before the single atomic afdata write. Any failure leaves all files unchanged.

emulate -L zsh
setopt errexit nounset pipefail no_unset

fail() {
  print -r -- "error: $1" >&2
  exit 1
}

if (( $# != 1 )); then
  print -r -- "usage: solution.zsh ROOT" >&2
  exit 2
fi

root=$1
[[ -n $root ]] || fail "ROOT is empty"

# Keep a leading dash from being read as an option by afdata.
case $root in
  -*) root=./$root ;;
esac

[[ ! -L $root ]] || fail "ROOT is a link"
[[ -d $root ]] || fail "ROOT is not a directory"

file=$root/ticket.json
[[ ! -L $file ]] || fail "ticket.json is a link"
[[ -f $file ]] || fail "ticket.json is missing or not a regular file"

# Hard links would let the write reach another path; reject them.
links=$(ls -ld -- "$file" | awk '{print $2}') || fail "cannot stat ticket.json"
[[ $links = 1 ]] || fail "ticket.json has multiple links"

# Structural checks through afdata: UTF-8, JSON syntax and duplicate keys are checked by the parser.
type_top=$(afdata type --input-format json "$file" --raw) || fail "ticket.json is not valid JSON"
[[ $type_top = object ]] || fail "top level is not an object"

afdata assert equals --input-format json "$file" /approved --equals-json true >/dev/null \
  || fail "approved is not boolean true"

afdata assert equals --input-format json "$file" /state --equals-text ready >/dev/null \
  || fail "state is not the string ready"

type_history=$(afdata type --input-format json "$file" /history --raw) \
  || fail "history is missing"
[[ $type_history = array ]] || fail "history is not an array"

draft=$(afdata bool has --input-format json "$file" /draft --raw) \
  || fail "cannot inspect draft"
case $draft in
  true|false) ;;
  *) fail "unexpected draft presence answer" ;;
esac

# One atomic write. The expectations are evaluated on the original document before any change.
if [[ $draft = true ]]; then
  afdata edit --input-format json "$file" \
    --expect /approved --equals-json true \
    --expect /state --equals-text ready \
    --set /state --text active \
    --add /history --text active \
    --unset /draft >/dev/null || fail "update rejected; ticket.json unchanged"
else
  afdata edit --input-format json "$file" \
    --expect /approved --equals-json true \
    --expect /state --equals-text ready \
    --set /state --text active \
    --add /history --text active >/dev/null || fail "update rejected; ticket.json unchanged"
fi

exit 0
