#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
#
# Reads ROOT/gate.jsonl (one protocol-v1 invocation whose terminal result
# has ready == true) and ROOT/groups.json (a JSON array of groups, each with
# a members array). Publishes the two distinct enabled primary member names,
# sorted by Unicode scalar value, as a JSON array in ROOT/route.json.
# All validation happens before anything is written; the only write is the
# atomic afdata publish of route.json. Nothing is left behind on failure.

die() {
  print -r -- "solution.zsh: error: $*" >&2
  exit 1
}

if (( $# != 1 )); then
  die "usage: solution.zsh ROOT"
fi

root=$1
[[ -n $root ]] || die "ROOT is empty"
if [[ ! -d $root || -L $root ]]; then
  die "ROOT must be a directory and not a link"
fi

gate=$root/gate.jsonl
groups=$root/groups.json
route=$root/route.json

if [[ ! -f $gate || -L $gate ]]; then
  die "gate.jsonl must be a regular file and not a link"
fi
if [[ ! -f $groups || -L $groups ]]; then
  die "groups.json must be a regular file and not a link"
fi
if [[ -e $route || -L $route ]]; then
  if [[ ! -f $route || -L $route ]]; then
    die "route.json must be a regular file when present"
  fi
fi

# 1. gate.jsonl: structurally valid protocol-v1 stream (log/progress may
#    precede; no data, unknown kinds, duplicate keys or trailing records),
#    terminal payload is a result (not an error) with ready == true.
afdata validate "$gate" --contract event-stream --input-format jsonl \
  </dev/null >/dev/null 2>&1 || die "gate.jsonl is not a valid protocol-v1 stream"

afdata assert equals "$gate" /ready --equals-json true --result \
  </dev/null >/dev/null 2>&1 || die "gate.jsonl does not hold a result with ready true"

# 2. groups.json: must be a raw JSON array (empty allowed; checked below).
groups_type=$(afdata type "$groups" --raw </dev/null) || die "groups.json is not parseable JSON"
[[ $groups_type == array ]] || die "groups.json must be a JSON array"

# 3. Validate every member of every group, then publish exactly two names.
#    --items /members expands the members of each group; every member must
#    have a boolean enabled. Enabled members must have a boolean primary and
#    a nonempty string name. Qualifying names are deduplicated, sorted by
#    Unicode scalar value, and the result must contain exactly two.
afdata query "$groups" --items /members \
  --require /enabled --type boolean \
  --where /enabled --equals-json true \
  --require /primary --type boolean \
  --require /name --type nonempty-string \
  --where /primary --equals-json true \
  --select /name --unique --sort --require-count 2 \
  --to json --output-file "$route" --replace \
  </dev/null >/dev/null 2>&1 || die "groups.json does not yield exactly two distinct enabled primary names"

exit 0
