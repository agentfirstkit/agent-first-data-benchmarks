#!/bin/bash
# Keep the reusable base. Each benchmark gets a disposable clone.
set -euo pipefail
export TART_NO_AUTO_PRUNE=1
base=afdata-macos
if ! tart get "$base" >/dev/null 2>&1; then
    tart clone ghcr.io/cirruslabs/macos-tahoe-base:latest "$base"
fi
tart get "$base"
