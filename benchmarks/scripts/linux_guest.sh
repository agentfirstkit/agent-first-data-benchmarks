#!/bin/bash
set -euo pipefail
[[ $(uname -s) == Linux && $PWD == /work ]]
cd src
if [[ "$1" == assess ]]; then
    exec python3 -B benchmarks/scripts/assess.py logs/*.jsonl
fi
if [[ "$1" == prompts ]]; then
    exec python3 -B benchmarks/scripts/guest.py prompts
fi
export CARGO_HOME=/work/cargo CARGO_NET_OFFLINE=true CARGO_PROFILE_DEV_DEBUG=0
cargo build --offline --locked --bin afdata >&2
export AFDATA_BIN=$PWD/target/debug/afdata
if [[ "$1" == export-binary ]]; then
    exec cat "$AFDATA_BIN"
fi
python3 -B benchmarks/scripts/run.py self-test >&2
if [[ "$1" == reviewed ]]; then
    exec python3 -B benchmarks/scripts/guest.py reviewed
fi
python3 -B benchmarks/scripts/device.py --python-control
python3 -B benchmarks/scripts/pipelines.py
python3 -B benchmarks/scripts/device.py --holdout --python-control
python3 -B benchmarks/scripts/composed_refs.py
