if (( $# < 1 )); then
    exit 2
fi

cd -- "$1" || exit 1

if [[ ! -f settings.json || -L settings.json ]]; then
    exit 1
fi

state=$(afdata read settings.json /sync/enabled --raw --require-type boolean)
status=$?
if (( status != 0 )); then
    exit 1
fi
if [[ $state != true && $state != false ]]; then
    exit 1
fi
if [[ $state == true ]]; then
    exit 0
fi

tmp=
cleanup() {
    if [[ -n $tmp ]]; then
        rm -f -- "$tmp"
        status=$?
        tmp=
        return "$status"
    fi
    return 0
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp --suffix=.json -- ./.settings.XXXXXX)
status=$?
if (( status != 0 )); then
    exit 1
fi

cp -p -- settings.json "$tmp"
status=$?
if (( status != 0 )); then
    exit 1
fi

afdata set "$tmp" /sync/enabled --json true --require-existing --require-type boolean >/dev/null
status=$?
if (( status != 0 )); then
    exit 1
fi

check=$(afdata read "$tmp" /sync/enabled --raw --require-type boolean)
status=$?
if (( status != 0 )) || [[ $check != true ]]; then
    exit 1
fi

mv -f -- "$tmp" settings.json
status=$?
if (( status != 0 )); then
    exit 1
fi
tmp=
exit 0
