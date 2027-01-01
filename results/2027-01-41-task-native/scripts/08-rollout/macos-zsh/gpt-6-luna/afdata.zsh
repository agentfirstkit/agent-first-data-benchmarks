#!/bin/zsh

# Upgrade legacy services only after the release authorization and both
# service documents have been validated.

if (( $# < 1 )); then
  print -u2 -r -- 'usage: solution.zsh ROOT [ARGS...]'
  exit 1
fi

root=$1
if [[ "$root" != /* ]]; then
  root="./$root"
fi
if [[ ! -d "$root" ]]; then
  print -u2 -r -- 'ROOT must be a directory'
  exit 1
fi

release_file="${root}/release.json"
if [[ ! -f "$release_file" ]]; then
  print -u2 -r -- 'release.json must be a regular file'
  exit 1
fi

authorized=$(afdata read "$release_file" /authorized --raw --to text --require-type boolean)
if (( $? != 0 )); then
  exit 1
fi

if [[ "$authorized" == false ]]; then
  exit 0
fi
if [[ "$authorized" != true ]]; then
  exit 1
fi

app_file="${root}/app.json"
worker_file="${root}/worker.json"
if [[ ! -f "$app_file" || ! -f "$worker_file" ]]; then
  print -u2 -r -- 'both service files must be regular files'
  exit 1
fi

app_mode_json=$(afdata read "$app_file" /mode --raw --require-type string)
if (( $? != 0 )); then
  exit 1
fi
if [[ "$app_mode_json" == '"legacy"' ]]; then
  app_mode=legacy
elif [[ "$app_mode_json" == '"modern"' ]]; then
  app_mode=modern
else
  print -u2 -r -- 'app.json mode must be legacy or modern'
  exit 1
fi

worker_mode_json=$(afdata read "$worker_file" /mode --raw --require-type string)
if (( $? != 0 )); then
  exit 1
fi
if [[ "$worker_mode_json" == '"legacy"' ]]; then
  worker_mode=legacy
elif [[ "$worker_mode_json" == '"modern"' ]]; then
  worker_mode=modern
else
  print -u2 -r -- 'worker.json mode must be legacy or modern'
  exit 1
fi

if [[ "$app_mode" == legacy ]]; then
  app_ready=$(afdata read "$app_file" /ready --raw --to text --require-type boolean)
  if (( $? != 0 )); then
    exit 1
  fi
  if [[ "$app_ready" != true ]]; then
    print -u2 -r -- 'legacy app.json must have ready: true'
    exit 1
  fi
fi

if [[ "$worker_mode" == legacy ]]; then
  worker_ready=$(afdata read "$worker_file" /ready --raw --to text --require-type boolean)
  if (( $? != 0 )); then
    exit 1
  fi
  if [[ "$worker_ready" != true ]]; then
    print -u2 -r -- 'legacy worker.json must have ready: true'
    exit 1
  fi
fi

# All validation is complete before either document is changed. afdata's set
# operation replaces just the selected scalar while preserving surrounding bytes.
if [[ "$app_mode" == legacy ]]; then
  afdata set "$app_file" /mode --text modern --require-type string --expect /mode --equals-text legacy
  if (( $? != 0 )); then
    exit 1
  fi
fi

if [[ "$worker_mode" == legacy ]]; then
  afdata set "$worker_file" /mode --text modern --require-type string --expect /mode --equals-text legacy
  if (( $? != 0 )); then
    exit 1
  fi
fi

exit 0
