#!/bin/sh
# One entry point. Reporting and unit tests never resolve a runtime or a key.
set -eu
base=$(cd "$(dirname "$0")" && pwd)
case "${1:-}" in
    start|resume|prepare|smoke|supplement|native|series|external)
        if [ "$1" = series ]; then
            case " $* " in
                *" --plan "*) exec python3 -I -B "$base/pi/runner.py" "$@" ;;
            esac
        fi
        if [ "$1" = native ]; then
            case " $* " in
                *" --report "*|*" --cleanup "*) exec python3 -I -B "$base/pi/runner.py" "$@" ;;
                *" --tasks "*|*" --tasks="*) ;;
                *) if [ ! -d "${2:-}/linux" ]; then
                       exec python3 -I -B "$base/pi/runner.py" "$@"
                   fi ;;
            esac
        fi
        if [ "$1" = supplement ]; then
            case " $* " in
                *" --windows-base "*|*" --windows-base="*) ;;
                *) exec python3 -I -B "$base/pi/runner.py" "$@" ;;
            esac
        fi
        # shellcheck source-path=SCRIPTDIR source=../../scripts/container-runtime.sh
        . "$base/../../scripts/container-runtime.sh"
        af_container_resolve ""
        export AF_CONTAINER_RUNTIME="$CONTAINER_RUNTIME"
        export CONTAINER_BIN
        ;;
    test)
        exec python3 -I -B "$base/pi/test_runner.py"
        ;;
esac
exec python3 -I -B "$base/pi/runner.py" "$@"
