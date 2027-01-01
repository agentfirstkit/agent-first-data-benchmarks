#!/bin/bash

if [ "$#" -lt 1 ]; then
    exit 1
fi

cd -- "$1" || exit 1

authorized=$(afdata read release.json /authorized --raw --require-type boolean) || exit 1
if [ "$authorized" = false ]; then
    exit 0
fi

# Validate both service modes before making any changes.
app_mode_is_legacy=$(afdata bool equals app.json /mode --equals-text legacy --raw) || exit 1
app_mode_is_modern=$(afdata bool equals app.json /mode --equals-text modern --raw) || exit 1
if [ "$app_mode_is_legacy" != true ] && [ "$app_mode_is_modern" != true ]; then
    exit 1
fi

worker_mode_is_legacy=$(afdata bool equals worker.json /mode --equals-text legacy --raw) || exit 1
worker_mode_is_modern=$(afdata bool equals worker.json /mode --equals-text modern --raw) || exit 1
if [ "$worker_mode_is_legacy" != true ] && [ "$worker_mode_is_modern" != true ]; then
    exit 1
fi

if [ "$app_mode_is_legacy" = true ]; then
    app_ready=$(afdata read app.json /ready --raw --require-type boolean) || exit 1
    if [ "$app_ready" != true ]; then
        exit 1
    fi
fi

if [ "$worker_mode_is_legacy" = true ]; then
    worker_ready=$(afdata read worker.json /ready --raw --require-type boolean) || exit 1
    if [ "$worker_ready" != true ]; then
        exit 1
    fi
fi

# All validation is complete; guarded scalar updates preserve surrounding bytes.
if [ "$app_mode_is_legacy" = true ]; then
    afdata set app.json /mode --text modern --require-existing --require-type string --expect /mode --equals-text legacy || exit 1
fi
if [ "$worker_mode_is_legacy" = true ]; then
    afdata set worker.json /mode --text modern --require-existing --require-type string --expect /mode --equals-text legacy || exit 1
fi

exit 0
