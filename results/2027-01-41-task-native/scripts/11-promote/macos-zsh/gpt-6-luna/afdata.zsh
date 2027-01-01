#!/bin/zsh

emulate -L zsh

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

(( $# == 1 )) || fail 'usage: solution.zsh ROOT'
root=$1
[[ -n $root ]] || fail 'ROOT must not be empty'

root_check=$root
while [[ $root_check == */ && $root_check != / ]]; do
  root_check=${root_check%/}
done
[[ ! -L $root_check ]] || fail 'ROOT must not be a symbolic link'
[[ -d $root_check ]] || fail 'ROOT must be an existing directory'

if [[ $root == /* ]]; then
  if [[ $root == / ]]; then
    ticket=/ticket.json
  else
    ticket=${root%/}/ticket.json
  fi
else
  ticket=./${root%/}/ticket.json
fi
[[ ! -L $ticket ]] || fail 'ticket.json must not be a symbolic link'
[[ -f $ticket ]] || fail 'ticket.json must be an existing regular file'

if root_value=$(afdata read "$ticket" --raw --require-type object); then
  :
else
  fail 'ticket.json must contain valid JSON with a top-level object'
fi

if approved_value=$(afdata read "$ticket" /approved --raw --require-type boolean); then
  :
else
  fail 'approved must be a boolean'
fi
[[ $approved_value == true ]] || fail 'approved must be true'

if state_value=$(afdata read "$ticket" /state --raw --require-type string); then
  :
else
  fail 'state must be a string'
fi
[[ $state_value == '"ready"' ]] || fail 'state must equal ready'

if history_value=$(afdata read "$ticket" /history --raw --require-type array); then
  :
else
  fail 'history must be an array'
fi

if afdata edit "$ticket" \
  --set /state --json '"active"' \
  --unset /draft \
  --add /history --json '"active"'; then
  exit 0
else
  fail 'could not update ticket.json'
fi
