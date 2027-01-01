set -euo pipefail

if (($# < 1)); then
  exit 1
fi

root_arg=$1
if [[ ! -d "$root_arg" ]]; then
  exit 1
fi
if ! cd -- "$root_arg"; then
  exit 1
fi
root_dir=$PWD

paused=$(afdata read policy.json /paused --require-type boolean --raw) || exit 1
if [[ $paused == true ]]; then
  exit 0
fi

recursive=$(afdata read policy.json /recursive --require-type boolean --raw) || exit 1
scope=$(afdata read policy.json /scope --require-type string --raw) || exit 1

case $scope in
  '"team"')
    selected=team
    ;;
  '"public"')
    granted=$(afdata read consent.json /granted --require-type boolean --raw) || exit 1
    if [[ $granted != true ]]; then
      exit 1
    fi
    selected=public
    ;;
  *)
    exit 1
    ;;
esac

if [[ ! -d "$selected" ]]; then
  exit 1
fi
if [[ -e index.json && ! -f index.json ]]; then
  exit 1
fi

stage_dir=$(mktemp -d "$root_dir/.index-stage.XXXXXXXX") || exit 1
cleanup() {
  if [[ -n ${stage_dir:-} ]]; then
    rm -rf -- "$stage_dir"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if [[ $recursive == true ]]; then
  afdata file list "$selected" --relative --suffix .md --recursive --output-file "$stage_dir/index.json" --under "$root_dir" || exit 1
else
  afdata file list "$selected" --relative --suffix .md --output-file "$stage_dir/index.json" --under "$root_dir" || exit 1
fi

mv -f -- "$stage_dir/index.json" "$root_dir/index.json" || exit 1
