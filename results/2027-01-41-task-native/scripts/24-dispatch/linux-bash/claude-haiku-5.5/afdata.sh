#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Reads ROOT/gate.jsonl (protocol-v1 stream that must end in result.ready == true)
# and ROOT/groups.json (JSON array of groups). Publishes ROOT/route.json with the
# two distinct primary names of enabled members, in Unicode scalar order.
# Nothing is written unless every check passes.

fail() {
  printf '%s\n' "solution.sh: $*" >&2
  exit 1
}

[ "$#" -ge 1 ] || fail "usage: solution.sh ROOT"

root=$1
case $root in
  -*) root=./$root ;;
esac

[ ! -L "$root" ] || fail "ROOT must not be a link"
[ -d "$root" ] || fail "ROOT must be a directory"

gate=$root/gate.jsonl
groups=$root/groups.json
route=$root/route.json

for f in "$gate" "$groups"; do
  [ ! -L "$f" ] || fail "input must not be a link: $f"
  [ -f "$f" ] || fail "missing regular file: $f"
done

if [ -e "$route" ] || [ -L "$route" ]; then
  [ ! -L "$route" ] || fail "route.json must not be a link"
  [ -f "$route" ] || fail "route.json exists and is not a regular file"
fi

# --- gate.jsonl: protocol-v1 stream, (log|progress)* then one result ---------
afdata validate "$gate" --contract event-stream --input-format jsonl >/dev/null ||
  fail "gate.jsonl is not a valid event stream"

kinds=$(afdata query "$gate" --input-format jsonl --select /kind --to lines --raw) ||
  fail "gate.jsonl kinds unreadable"

seen_result=0
bad_kind=0
while IFS= read -r kind; do
  if [ "$seen_result" -ne 0 ]; then
    bad_kind=1
    break
  fi
  case $kind in
    log|progress) ;;
    result) seen_result=1 ;;
    *) bad_kind=1; break ;;
  esac
done < <(printf '%s\n' "$kinds")

[ "$bad_kind" -eq 0 ] || fail "gate.jsonl has a disallowed or trailing record"
[ "$seen_result" -eq 1 ] || fail "gate.jsonl has no result record"

ready=$(afdata query "$gate" --input-format jsonl \
  --where /kind --equals-text result \
  --require /result/ready --type boolean \
  --select /result/ready --to lines --raw --require-count 1) ||
  fail "gate.jsonl result.ready is not a single boolean"

[ "$ready" = true ] || fail "gate.jsonl result.ready is not true"

# --- groups.json: raw JSON array of groups with members arrays --------------
gtype=$(afdata type "$groups" --raw) || fail "groups.json is not parseable JSON"
[ "$gtype" = array ] || fail "groups.json must be a JSON array"

afdata query "$groups" --require /members --type array --raw >/dev/null ||
  fail "every group needs a members array"

# Every member needs boolean enabled. Enabled members need boolean primary and
# a nonempty name. Publish exactly two distinct primary names, sorted.
afdata query "$groups" --items /members \
  --require /enabled --type boolean \
  --where /enabled --equals-json true \
  --require /primary --type boolean \
  --require /name --type nonempty-string \
  --where /primary --equals-json true \
  --select /name --unique --sort --require-count 2 \
  --output-file "$route" --replace >/dev/null ||
  fail "groups.json does not yield exactly two distinct enabled primary names"

exit 0
