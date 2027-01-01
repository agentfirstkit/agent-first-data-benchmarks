#!/bin/zsh -f

if (( $# < 1 )) || [[ -z "$1" ]]; then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 1
fi

root="$1"
policy_path="$root/policy.json"
routes_path="$root/routes.json"

if ! enabled=$(afdata read "$policy_path" /enabled --require-type boolean --raw); then
  print -u2 -- "invalid policy.json or enabled field"
  exit 1
fi

if [[ "$enabled" == "false" ]]; then
  exit 0
fi
if [[ "$enabled" != "true" ]]; then
  print -u2 -- "enabled must be a boolean"
  exit 1
fi

selected=""
for source in primary backup; do
  healthy_path="$root/$source.json"
  healthy=$(afdata read "$healthy_path" /healthy --require-type boolean --raw) || {
    print -u2 -- "invalid or missing health in $source.json"
    exit 1
  }

  if [[ "$healthy" == "true" ]]; then
    selected="$source"
    break
  elif [[ "$healthy" != "false" ]]; then
    print -u2 -- "healthy must be a boolean in $source.json"
    exit 1
  fi
done

if [[ -z "$selected" ]]; then
  print -u2 -- "no healthy source"
  exit 1
fi

scan_dir="$root/$selected"
exact_file="$scan_dir/.json"

files_json=$(afdata file list "$scan_dir" --relative --suffix .json --raw) || {
  print -u2 -- "cannot list selected directory"
  exit 1
}

other_files_json=$(afdata query - \
  --where '' --not-equals-text .json \
  --raw <<< "$files_json") || {
  print -u2 -- "cannot prepare file list"
  exit 1
}

names_json=$(afdata query --files - --root "$scan_dir" \
  --require /live --type boolean \
  --require /name --type nonempty-string \
  --where /live --equals-json true \
  --select /name \
  --raw <<< "$other_files_json") || {
  print -u2 -- "invalid scan input"
  exit 1
}

exact_list=$(afdata file list "$scan_dir" --relative --name .json --raw) || {
  print -u2 -- "cannot list selected directory"
  exit 1
}

if [[ "$exact_list" == '[]' ]]; then
  exact_names_json='[]'
else
  exact_doc=$(afdata array --raw --json-file "$exact_file") || {
    print -u2 -- "invalid scan input"
    exit 1
  }
  exact_names_json=$(afdata query - \
    --require /live --type boolean \
    --require /name --type nonempty-string \
    --where /live --equals-json true \
    --select /name \
    --raw <<< "$exact_doc") || {
    print -u2 -- "invalid scan input"
    exit 1
  }
fi

combined_json=$(afdata array --raw --json "$names_json" --json "$exact_names_json") || {
  print -u2 -- "cannot combine routes"
  exit 1
}

tool_output=$(afdata query - \
  --items '' \
  --sort \
  --unique \
  --output-file "$routes_path" \
  --replace <<< "$combined_json") || {
  print -u2 -- "$tool_output"
  exit 1
}
