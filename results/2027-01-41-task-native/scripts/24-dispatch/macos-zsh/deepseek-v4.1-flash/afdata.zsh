#!/bin/zsh
emulate -L zsh
setopt PIPE_FAIL
setopt NO_UNSET

if (( $# != 1 )); then
    exit 1
fi

root=$1
if [[ -z "$root" ]]; then
    exit 1
fi

# Remove trailing slashes except for the filesystem root itself.
while [[ "$root" == */ && "$root" != "/" ]]; do
    root=${root%/}
done

if [[ ! -d "$root" || -L "$root" ]]; then
    exit 1
fi

# Make path construction independent of leading-dash relative names.
if [[ "$root" != /* ]]; then
    root="$PWD/$root"
fi

gate="$root/gate.jsonl"
groups="$root/groups.json"
route="$root/route.json"

if [[ ! -f "$gate" || -L "$gate" ]]; then
    exit 1
fi
if [[ ! -f "$groups" || -L "$groups" ]]; then
    exit 1
fi
if [[ -e "$route" || -L "$route" ]]; then
    if [[ ! -f "$route" || -L "$route" ]]; then
        exit 1
    fi
fi

# Validate the protocol-v1 invocation and require one final result with ready=true.
afdata validate "$gate" --contract event-stream >/dev/null 2>&1
rc=$?
if (( rc != 0 )); then
    exit 1
fi

ready=$(afdata bool equals "$gate" /ready --result --equals-json true --raw 2>/dev/null)
rc=$?
if (( rc != 0 )); then
    exit 1
fi
if [[ "$ready" != "true" ]]; then
    exit 1
fi

# Validate groups.json: root array, each group object has a members array,
# each member is an object with a boolean enabled field.
afdata read "$groups" --require-type array --raw >/dev/null 2>&1
rc=$?
if (( rc != 0 )); then
    exit 1
fi

afdata query "$groups" --require /members --type array --raw >/dev/null 2>&1
rc=$?
if (( rc != 0 )); then
    exit 1
fi

afdata query "$groups" --items /members --require /enabled --type boolean --raw >/dev/null 2>&1
rc=$?
if (( rc != 0 )); then
    exit 1
fi

# For enabled members only, require boolean primary and nonempty string name.
afdata query "$groups" --items /members --where /enabled --equals-json true --require /primary --type boolean --require /name --type nonempty-string --raw >/dev/null 2>&1
rc=$?
if (( rc != 0 )); then
    exit 1
fi

# Collect qualifying primary names, deduplicate, sort by Unicode scalar value,
# and require exactly two distinct names.
route_json=$(afdata query "$groups" --items /members --where /enabled --equals-json true --where /primary --equals-json true --select /name --unique --sort --require-count 2 --raw 2>/dev/null)
rc=$?
if (( rc != 0 )); then
    exit 1
fi

# Publish atomically only after every check has passed.
printf '%s' "$route_json" | afdata read - --output-file "$route" --replace --under "$root" >/dev/null 2>&1
rc=$?
if (( rc != 0 )); then
    exit 1
fi

exit 0
