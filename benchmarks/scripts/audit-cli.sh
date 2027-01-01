#!/bin/bash
# Guest-only probe. Only a separate failure replay installs refusal markers.
dir=${0%/*}
log=${AFDATA_AUDIT_DIR:?}/$$
classify_operation() {
    # Persist only a fixed operation label and exit status, never a supplied path
    # or value. Unknown commands and help requests get no adoption credit.
    # The Bash kit sends its checked operation after the separator. Unwrap it
    # for the operation label, preserving the original argv for execution.
    if [[ ${1-} == shell && ${2-} == step ]]; then
        shift 2
        while [[ $# -gt 0 && $1 != -- ]]; do shift; done
        if [[ $# -gt 0 ]]; then shift; else set -- shell; fi
    fi
    operation=other
    case ${1-} in
        file) case ${2-} in
            stage) operation=batch_copy ;;
            copy|rename|remove|trash|guard|list) operation=$2 ;;
        esac ;;
        text) case ${2-} in replace|find|lines) operation=$2 ;; esac ;;
        read|type|query|summarize|merge|count|keys|paths|path) operation=$1 ;;
        plan) if [[ ${2-} == apply ]]; then operation=plan_apply; fi ;;
        get|set|add|edit|unset|object|array|bool|assert|validate|lint|render|shell) operation=$1 ;;
    esac
    for arg in "$@"; do
        case $arg in
            --help|--version|--docs) operation=discovery ;;
            --) break ;;
        esac
    done
}
classify_operation "$@"
if [[ -f "$dir/real/refuse-$operation" ]]; then
    printf '{"operation":"%s","status":1,"injected":true}\n' "$operation" > "$log.meta"
    printf '%s\n' '{"kind":"error","error":{"code":"probe_refused","message":"Operation refused before execution"}}' >&2
    exit 1
fi
"$dir/real/afdata" "$@" 2>"$log"
status=$?
if [[ -s "$log" ]]; then /bin/cat "$log" >&2; fi
printf '{"operation":"%s","status":%d}\n' "$operation" "$status" > "$log.meta"
exit "$status"
