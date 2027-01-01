#!/bin/zsh

# Publish ROOT/route.json only after validating every input.

if (( $# < 1 )) || [[ -z "$1" ]]; then
  exit 2
fi

ROOT=$1
case "$ROOT" in
  /*) ;;
  *) ROOT="./$ROOT" ;;
esac

gate="$ROOT/gate.jsonl"
groups="$ROOT/groups.json"
route="$ROOT/route.json"

tmp=''
cleanup() {
  if [[ -n "$tmp" ]]; then
    afdata file remove "$tmp" --under "$ROOT" >/dev/null
    local cleanup_status=$?
    if (( cleanup_status != 0 )); then
      return $cleanup_status
    fi
  fi
  return 0
}
trap 'cleanup' EXIT
trap 'exit 1' HUP INT TERM

[[ -d "$ROOT" && ! -L "$ROOT" ]] || exit 1
[[ -f "$gate" && ! -L "$gate" ]] || exit 1
[[ -f "$groups" && ! -L "$groups" ]] || exit 1

if [[ -L "$route" ]]; then
  exit 1
fi
if [[ -e "$route" && ! -f "$route" ]]; then
  exit 1
fi

ready=$(afdata bool equals "$gate" /ready --equals-json true --result --raw)
af_status=$?
(( af_status == 0 )) || exit 1
[[ "$ready" == true ]] || exit 1

groups_type=$(afdata type "$groups" --raw)
af_status=$?
(( af_status == 0 )) || exit 1
[[ "$groups_type" == array ]] || exit 1

afdata query "$groups" --require /members --type array --raw --to json >/dev/null
af_status=$?
(( af_status == 0 )) || exit 1

# All members must have a boolean enabled field. For enabled members, validate
# primary and name before selecting only the enabled primary names.
tmp=$(mktemp "$ROOT/.route.json.tmp.XXXXXXXX")
af_status=$?
(( af_status == 0 )) || exit 1

# afdata performs JSON expansion, validation, deduplication, scalar sorting,
# count checking, and UTF-8 serialization before the staged bytes are renamed.
afdata query "$groups" \
  --items /members \
  --require /enabled --type boolean \
  --where /enabled --equals-json true \
  --require /primary --type boolean \
  --require /name --type nonempty-string \
  --where /primary --equals-json true \
  --select /name \
  --unique --sort --require-count 2 \
  --to json --output-file "$tmp" --replace >/dev/null
af_status=$?
(( af_status == 0 )) || exit 1

afdata file rename "$tmp" "$route" --replace --under "$ROOT" >/dev/null
af_status=$?
(( af_status == 0 )) || exit 1
tmp=''

exit 0
