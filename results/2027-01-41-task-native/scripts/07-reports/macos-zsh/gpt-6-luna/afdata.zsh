#!/bin/zsh

# Build ROOT/result.json from the JSON reports directly inside ROOT/in.

if (( $# < 1 )); then
  print -u2 -- "usage: $0 ROOT"
  exit 2
fi

root=${1:A}
input_dir="$root/in"
output_file="$root/result.json"

if [[ ! -d "$input_dir" || ! -r "$input_dir" || ! -x "$input_dir" ]]; then
  print -u2 -- "error: input directory is missing or unreadable: $input_dir"
  exit 1
fi

# A symlink target could escape ROOT; do not publish through a symlink.
if [[ -L "$output_file" ]]; then
  print -u2 -- "error: result.json must not be a symlink"
  exit 1
fi
if [[ -e "$output_file" && ! -f "$output_file" ]]; then
  print -u2 -- "error: result.json is not a regular file"
  exit 1
fi

# D includes dotfiles, N allows an empty collection, and . selects regular files.
reports=( "$input_dir"/*.json(ND.) )

# Check every root value independently: the directory query treats array roots as
# collections, but each report is required to be an object.
for report in "${reports[@]}"; do
  if [[ ! -r "$report" ]]; then
    print -u2 -- "error: unreadable report: $report"
    exit 1
  fi
  report_type=$(afdata type "$report" --max-input-bytes 9007199254740991 --raw)
  command_rc=$?
  if (( command_rc != 0 )); then
    print -u2 -- "error: could not read report: $report"
    exit 1
  fi
  if [[ "$report_type" != object ]]; then
    print -u2 -- "error: report root must be an object: $report"
    exit 1
  fi
done

# afdata validates both required fields for every report before filtering. Its
# string sort is ordinal; projection preserves duplicate ids and emits JSON.
afdata query --directory "$input_dir" --suffix .json \
  --max-input-bytes 9007199254740991 \
  --require /id --type nonempty-string \
  --require /ok --type boolean \
  --where /ok --equals-json true \
  --select /id --sort \
  --output-file "$output_file" --replace
command_rc=$?
if (( command_rc != 0 )); then
  print -u2 -- "error: report validation or result publication failed"
  exit 1
fi

exit 0
