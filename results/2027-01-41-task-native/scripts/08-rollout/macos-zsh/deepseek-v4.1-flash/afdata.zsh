#!/bin/zsh
set -u

if (( $# < 1 )); then
  exit 1
fi

root=$1
release_file="$root/release.json"
app_file="$root/app.json"
worker_file="$root/worker.json"

authorized=$(afdata read "$release_file" /authorized --require-type boolean --raw) || exit 1
if [[ "$authorized" == "false" ]]; then
  exit 0
fi
if [[ "$authorized" != "true" ]]; then
  exit 1
fi

app_is_legacy=$(afdata bool equals "$app_file" /mode --equals-json '"legacy"' --raw) || exit 1
app_is_modern=$(afdata bool equals "$app_file" /mode --equals-json '"modern"' --raw) || exit 1
if [[ "$app_is_legacy" == "true" && "$app_is_modern" == "false" ]]; then
  app_legacy=1
elif [[ "$app_is_legacy" == "false" && "$app_is_modern" == "true" ]]; then
  app_legacy=0
else
  exit 1
fi

if (( app_legacy )); then
  app_mode_type=$(afdata read "$app_file" /mode --require-type string --raw) || exit 1
  if [[ -z "$app_mode_type" ]]; then
    exit 1
  fi
  app_ready=$(afdata read "$app_file" /ready --require-type boolean --raw) || exit 1
  if [[ "$app_ready" != "true" ]]; then
    exit 1
  fi
fi

worker_is_legacy=$(afdata bool equals "$worker_file" /mode --equals-json '"legacy"' --raw) || exit 1
worker_is_modern=$(afdata bool equals "$worker_file" /mode --equals-json '"modern"' --raw) || exit 1
if [[ "$worker_is_legacy" == "true" && "$worker_is_modern" == "false" ]]; then
  worker_legacy=1
elif [[ "$worker_is_legacy" == "false" && "$worker_is_modern" == "true" ]]; then
  worker_legacy=0
else
  exit 1
fi

if (( worker_legacy )); then
  worker_mode_type=$(afdata read "$worker_file" /mode --require-type string --raw) || exit 1
  if [[ -z "$worker_mode_type" ]]; then
    exit 1
  fi
  worker_ready=$(afdata read "$worker_file" /ready --require-type boolean --raw) || exit 1
  if [[ "$worker_ready" != "true" ]]; then
    exit 1
  fi
fi

if (( app_legacy )); then
  afdata set "$app_file" /mode --text modern --expect /mode --equals-json '"legacy"' >/dev/null || exit 1
fi
if (( worker_legacy )); then
  afdata set "$worker_file" /mode --text modern --expect /mode --equals-json '"legacy"' >/dev/null || exit 1
fi

exit 0
