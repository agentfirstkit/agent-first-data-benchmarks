#!/bin/bash
set -euo pipefail
[[ "$(sysctl -n hw.model)" == VirtualMac* ]] || exit 2
case "$1" in
  prompts)
    mkdir -p prompts
    for task in inventory pages replace settings; do
      python3 -B benchmarks/scripts/run.py prompt "$task" --shell bash --arm strict >"prompts/$task"
    done
    ;;
  format) cargo fmt --all ;;
  bash-kit) AFDATA_BIN="$PWD/target/debug/afdata" bash tests/bash_e2e.sh ;;
  delivery)
    cargo build --locked --offline --bin afdata
    AFDATA_BIN="$PWD/target/debug/afdata" python3 -B -m unittest discover -s benchmarks/scripts -p delivery_checks.py -v
    ;;
  warm) cargo build --locked --offline --bin afdata ;;
  check)
    cargo fmt --all -- --check
    cargo check --offline --locked --no-default-features --features cli,schema-validate --bin afdata
    cargo clippy --offline --locked --bin afdata --tests -- -D warnings
    cargo test --offline --locked --lib --tests --no-fail-fast
    cargo build --offline --locked --bin afdata
    target/debug/afdata --docs >cli.md
    ;;
  focus)
    cargo test --offline --locked --test cli_surface --test shell_policy
    cargo build --offline --locked --bin afdata
    target/debug/afdata --docs >cli.md
    ;;
  *) exit 2 ;;
esac
