#!/bin/zsh

# Refresh ROOT/routes.json from the first healthy source.
if (( $# < 1 )); then
  print -u2 -- 'usage: solution.zsh ROOT [ARGS...]'
  exit 2
fi

if ! cd -- "$1"; then
  print -u2 -- 'ROOT is not an accessible directory'
  exit 1
fi
root=$PWD

# Validate the policy before inspecting any source or destination.
enabled=$(afdata read "$root/policy.json" /enabled --require-type boolean --raw)
af_rc=$?
if (( af_rc != 0 )); then
  print -u2 -- 'invalid or missing policy.json enabled boolean'
  exit 1
fi
if [[ $enabled == false ]]; then
  exit 0
fi

selected=''
for candidate in primary backup; do
  healthy=$(afdata read "$root/$candidate.json" /healthy --require-type boolean --raw)
  af_rc=$?
  if (( af_rc != 0 )); then
    print -u2 -- "invalid or missing $candidate.json healthy boolean"
    exit 1
  fi
  if [[ $healthy == true ]]; then
    selected=$candidate
    break
  fi
done

if [[ -z $selected ]]; then
  print -u2 -- 'neither primary nor backup is healthy'
  exit 1
fi

# afdata validates every matching direct .json file before publishing output.
afdata query --directory "$root/$selected" --suffix .json \
  --require /live --type boolean \
  --require /name --type nonempty-string \
  --where /live --equals-json true \
  --select /name --sort --unique --to json \
  --output-file "$root/routes.json" --replace
af_rc=$?
if (( af_rc != 0 )); then
  exit "$af_rc"
fi
exit 0
