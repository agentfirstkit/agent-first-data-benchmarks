#!/bin/zsh

emulate -L zsh

if (( $# != 1 )); then
  print -u2 -- 'usage: solution.zsh ROOT'
  exit 2
fi

root_arg=$1
if [[ ! -d "$root_arg" || -L "$root_arg" ]]; then
  print -u2 -- 'ROOT must be a directory'
  exit 1
fi

if ! cd -P -- "$root_arg"; then
  print -u2 -- 'cannot enter ROOT'
  exit 1
fi

recording_file="$PWD/recording.yaml"
if [[ ! -f "$recording_file" || -L "$recording_file" ]]; then
  print -u2 -- 'recording.yaml must be a regular file'
  exit 1
fi

# Parse and type-check the value before attempting any write. afdata rejects
# malformed YAML and duplicate mapping keys; the typed read also rejects a
# missing path and every non-boolean value.
if ! capture_value=$(afdata read "$recording_file" /audio/capture --require-type boolean --raw); then
  exit 1
fi
if [[ "$capture_value" != true ]]; then
  print -u2 -- 'audio.capture must be boolean true'
  exit 1
fi

# The guarded scalar update preserves the original YAML bytes outside the
# value token and rechecks the expected type and value before publication.
afdata set "$recording_file" /audio/capture --json false \
  --require-existing --require-type boolean \
  --expect /audio/capture --equals-json true
update_rc=$?
if (( update_rc != 0 )); then
  exit "$update_rc"
fi

exit 0
