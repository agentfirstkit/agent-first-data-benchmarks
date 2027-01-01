#!/bin/zsh
emulate -L zsh
setopt NO_UNSET

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# != 1 )); then
  fail 'expected exactly one ROOT argument'
fi

root_arg=$1
[[ -n $root_arg ]] || fail 'ROOT must be nonempty'
if [[ $root_arg == /* ]]; then
  root=$root_arg
else
  root="$PWD/$root_arg"
fi

[[ -d $root && ! -L $root ]] || fail 'ROOT must be a non-link directory'
feed="$root/feed.jsonl"
output="$root/names.json"
[[ -f $feed && ! -L $feed ]] || fail 'feed.jsonl must be a non-link regular file'
if [[ -L $output ]]; then
  fail 'names.json must not be a link'
fi
if [[ -e $output && ! -f $output ]]; then
  fail 'names.json must be a regular file when it exists'
fi

# AFDATA validates the complete protocol-v1 stream through EOF, expands every
# data.rows array, checks every row (including inactive rows), then selects,
# sorts and deduplicates active names before returning JSON bytes.
if names_json=$(afdata query --from-events "$feed" --uncounted-events \
    --items /rows \
    --require /active --type boolean \
    --require /name --type nonempty-string \
    --where /active --equals-json true \
    --select /name --sort --unique \
    --raw --to json); then
  :
else
  exit 1
fi

stage=''
cleanup() {
  local cleanup_rc=$?
  if [[ -n $stage && ( -e $stage || -L $stage ) ]]; then
    if ! rm -f -- "$stage"; then
      print -u2 -r -- 'solution.zsh: could not remove the staging file'
      cleanup_rc=1
    fi
  fi
  return $cleanup_rc
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if stage=$(mktemp "$root/.names.json.XXXXXXXX"); then
  :
else
  fail 'could not create a staging file'
fi
if ! print -r -- "$names_json" > "$stage"; then
  fail 'could not write the staged JSON array'
fi
if ! mv -f -- "$stage" "$output"; then
  fail 'could not publish names.json'
fi
stage=''
exit 0
