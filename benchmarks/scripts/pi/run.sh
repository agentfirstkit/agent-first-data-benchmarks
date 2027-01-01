#!/bin/sh
set -eu
dir=$(cd "$(dirname "$0")" && pwd)
# shellcheck source-path=SCRIPTDIR source=../../../scripts/container-runtime.sh
. "$dir/../../../scripts/container-runtime.sh"
af_container_resolve ""
if [ "${1:-}" = --robust-external ]; then
    shift
    exec python3 -I -B "$dir/robust_external.py" --runtime "$CONTAINER_BIN" "$@"
fi
if [ "${1:-}" = --robust ]; then
    shift
    exec python3 -I -B "$dir/robust.py" --runtime "$CONTAINER_BIN" "$@"
fi
if [ "${1:-}" = --terminal ]; then
    shift
    exec python3 -I -B "$dir/terminal_tasks.py" --runtime "$CONTAINER_BIN" "$@"
fi
if [ "${1:-}" = --public ]; then
    shift
    exec python3 -I -B "$dir/transfer.py" --runtime "$CONTAINER_BIN" "$@"
fi
exec python3 -I -B "$dir/pilot.py" --runtime "$CONTAINER_BIN" "$@"
