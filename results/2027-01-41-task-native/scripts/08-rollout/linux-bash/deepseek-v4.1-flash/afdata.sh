if [ "$#" -lt 1 ]; then
  exit 1
fi

root=$1
if [ -z "$root" ]; then
  exit 1
fi
case "$root" in
  /*) ;;
  *) root="./$root" ;;
esac

release="$root/release.json"
app="$root/app.json"
worker="$root/worker.json"

authorized=$(afdata read "$release" /authorized --require-type boolean --raw) || exit 1
if [ "$authorized" = false ]; then
  exit 0
fi
if [ "$authorized" != true ]; then
  exit 1
fi

service_mode=
validate_service() {
  local file=$1
  local is_legacy
  local is_modern
  local check

  is_legacy=$(afdata bool equals "$file" /mode --equals-json '"legacy"' --raw) || return 1
  if [ "$is_legacy" = true ]; then
    check=$(afdata assert equals "$file" /ready --equals-json true 2>&1) || return 1
    service_mode=legacy
    return 0
  fi

  [ "$is_legacy" = false ] || return 1
  is_modern=$(afdata bool equals "$file" /mode --equals-json '"modern"' --raw) || return 1
  [ "$is_modern" = true ] || return 1
  service_mode=modern
}

validate_service "$app" || exit 1
app_mode=$service_mode
validate_service "$worker" || exit 1
worker_mode=$service_mode

if [ "$app_mode" = legacy ]; then
  check=$(afdata set "$app" /mode --json '"modern"' 2>&1) || exit 1
fi
if [ "$worker_mode" = legacy ]; then
  check=$(afdata set "$worker" /mode --json '"modern"' 2>&1) || exit 1
fi

exit 0
