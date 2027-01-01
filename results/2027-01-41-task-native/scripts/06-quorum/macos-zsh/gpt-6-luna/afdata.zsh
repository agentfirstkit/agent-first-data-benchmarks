#!/bin/zsh

# Reconcile a deployment vote under ROOT.
if (( $# < 1 )); then
  exit 2
fi

ROOT=$1
if [[ "$ROOT" != /* ]]; then
  ROOT="$PWD/$ROOT"
fi
state_path="$ROOT/state.json"

# Read one required boolean with afdata; keep command failures observable.
read_boolean() {
  local file=$1 pointer=$2 value
  value=$(afdata read "$file" "$pointer" --raw --require-type boolean) || return 1
  print -r -- "$value"
}

[[ -d "$ROOT" && -f "$state_path" ]] || exit 1
afdata read "$state_path" --raw --require-type object >/dev/null || exit 1
frozen=$(read_boolean "$state_path" /frozen) || exit 1
if [[ "$frozen" == true ]]; then
  exit 0
fi

votes=("$ROOT/a.json" "$ROOT/b.json" "$ROOT/c.json")
approvals=0
any_veto=false

# Validate every vote document and both required top-level boolean fields.
for vote_file in "${votes[@]}"; do
  [[ -f "$vote_file" ]] || exit 1
  afdata read "$vote_file" --raw --require-type object >/dev/null || exit 1
  approve=$(read_boolean "$vote_file" /approve) || exit 1
  veto=$(read_boolean "$vote_file" /veto) || exit 1
  [[ "$approve" == true || "$approve" == false ]] || exit 1
  [[ "$veto" == true || "$veto" == false ]] || exit 1
  if [[ "$approve" == true ]]; then
    (( approvals += 1 ))
  fi
  if [[ "$veto" == true ]]; then
    any_veto=true
  fi
done

if [[ "$any_veto" == true ]]; then
  exit 1
fi
if (( approvals < 2 )); then
  exit 0
fi

# A winning vote requires an existing string channel. Validate before writing.
channel=$(afdata read "$state_path" /channel --raw --require-type string) || exit 1
afdata set "$state_path" /channel stable --require-existing --require-type string >/dev/null || exit 1
exit 0
