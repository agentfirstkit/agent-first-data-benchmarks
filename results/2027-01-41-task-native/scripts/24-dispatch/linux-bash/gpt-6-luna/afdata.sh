if (($# < 1)); then
    exit 1
fi

root=$1
if [[ -z $root ]]; then
    exit 1
fi
case $root in
    /*) ;;
    *) root=./$root ;;
esac

gate=$root/gate.jsonl
groups=$root/groups.json
route=$root/route.json

if [[ ! -d $root || -L $root ]]; then
    exit 1
fi
if [[ ! -f $gate || -L $gate || ! -f $groups || -L $groups ]]; then
    exit 1
fi
if [[ -e $route || -L $route ]]; then
    if [[ ! -f $route || -L $route ]]; then
        exit 1
    fi
fi

# A result-only protocol-v1 stream whose terminal payload says ready=true.
gate_check=$(afdata assert equals "$gate" /ready --equals-json true --result) || exit 1

# Validate every group and every member's required structural field.
groups_check=$(afdata query "$groups" --require /members --type array --raw) || exit 1
members_check=$(afdata query "$groups" --items /members --require /enabled --type boolean --select /enabled --raw) || exit 1
[[ -n $gate_check && -n $groups_check && -n $members_check ]] || exit 1

# Validate enabled members, then select enabled primaries and canonicalize names.
names=$(afdata query "$groups" \
    --items /members \
    --where /enabled --equals-json true \
    --require /primary --type boolean \
    --require /name --type nonempty-string \
    --where /primary --equals-json true \
    --select /name --sort --unique --min-count 2 --max-count 2 --raw) || exit 1

# Stage in ROOT so the final rename is an atomic replacement on the same filesystem.
tmp=
cleanup() {
    if [[ -n $tmp ]]; then
        rm -f -- "$tmp" || :
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp -- "$root/.route.json.XXXXXX") || exit 1
printf '%s' "$names" > "$tmp" || exit 1
mv -f -- "$tmp" "$route" || exit 1
tmp=
exit 0
