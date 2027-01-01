# Reproduce the portable script benchmark

Run from the root of the Agent-First Data checkout. There are three separate
operations. Only fresh sampling uses a model account.

## Check the published arithmetic

```sh
python3 -I -B benchmarks/scripts/pi/measure.py check --requested
python3 -I -B benchmarks/scripts/pi/public_results.py
```

This offline check needs Python 3.9 or newer. It verifies the plan, guidance
hashes, reference coverage, submitted script hashes and sizes, guest coverage
and recorded case counts. It recomputes the joint and paired verdicts from
the per-platform evidence and prints the tables. It also reconstructs the
earlier lint gate from the published diagnostics. The second command checks
the [public task pilot](public/README.md) separately. These checks cannot authenticate a
provider response or prove that the recorded case verdicts were correct.

## Regrade the saved scripts without a model

Read [the scripts as text](submissions.json) before packaging. Treat them as
untrusted programs. Run them only inside disposable guests. Each platform
uses one new guest for the reviewed batch and resets the workspace for each
case. Use a separate batch for programs from another trust domain.

Use a Mac with Apple silicon, a working [container runtime](../README.md),
a local `rust:1.100.1-trixie` image, and a clean, stopped
[Tart base](../README.md#standard-macos-workflow) called `afdata-macos`.
Make sure the locked Rust crates are already in the local crates.io cache.
Linux rebuilds offline from tracked files and this cache. The macOS
controller takes a reviewed arm64 binary. To build it with the repository
test entry point, run `bash scripts/test.sh scripts` and use
`target/gate/afdata` under the default Cargo target directory.

Set `D` to a new private directory outside the checkout and `BIN` to the
absolute path of that macOS executable. Use a new directory on each run.
The controller materializes the JSON strings as data files.

```sh
B=benchmarks/scripts
python3 -I -B "$B/pi/study.py" replay "$B/portable" "$D/replay"
bash "$B/linux.sh" --reviewed "$D/replay/review.json" > "$D/linux.jsonl"
python3 -I -B "$B/tart_vm.py" --afdata "$BIN" --reviewed "$D/replay/review.json" > "$D/mac.jsonl"
python3 -I -B "$B/pi/measure.py" compare "$B/portable" "$D/linux.jsonl" "$D/mac.jsonl"
```

`compare` checks the complete set of script, task, mode and platform
identities. It reconstructs the clean, instrumented and refusal counts and
the failed cases. It reports differences in the OS version and executable
hash, since a new build can differ. Any other change in the evidence
fails the comparison. The primary, live study requires matching binary
hashes between generation and grading.

For the direct instruction follow-up, review the separate
[archive](requested/submissions.json) and repeat these commands with
`"$B/portable/requested"` as the input folder to `replay` and `compare`.
Use new paths for the replay directory and both logs. Keep the original
evidence files for comparison.

## Sample new answers

Use another empty private `D`. Keep the SDK and logs outside the source
tree. Set `B` and `BIN` as above. First calibrate the two environments
with the independent [reference scripts](../portable_refs.py).

```sh
python3 -I -B "$B/pi/study.py" references "$D/refs"
bash "$B/linux.sh" --reviewed "$D/refs/review.json" > "$D/refs-linux.jsonl"
python3 -I -B "$B/tart_vm.py" --afdata "$BIN" --reviewed "$D/refs/review.json" > "$D/refs-mac.jsonl"
python3 -I -B "$B/pi/measure.py" controls "$D/refs" "$D/refs-linux.jsonl" "$D/refs-mac.jsonl"
```

Follow [Pi setup and preflight](../pi/README.md#run-one-pair) for SDK
1.12.0, the exported Linux executable and the smoke test. Keep the binary
pair and prompts fixed throughout. The command below makes **paid requests**
via OpenRouter for slot 1. `KEY_FILE` points to a private credential on
the controller. Each call creates its own directory and sibling log.

```sh
python3 -I -B "$B/pi/study.py" run 1 --sdk "$D/sdk" --key-file "$KEY_FILE" --linux "$D/afdata-linux" --mac "$BIN" --out "$D/slot-01"
```

Run each remaining row of [plan.csv](plan.csv) in order using its 1-based
index and a fresh `--out`. Include every session that reached the model.
Keep failures and timeouts. Review each trace and final source as text.
Do not include a pre-model boot failure in the directory list below.
Use the actual directories if their names differ from the glob.

```sh
python3 -I -B "$B/pi/discovery.py" prepare "$D/score" "$D"/slot-?? --plan "$B/portable/plan.csv"
bash "$B/linux.sh" --reviewed "$D/score/review.json" > "$D/score-linux.jsonl"
python3 -I -B "$B/tart_vm.py" --afdata "$BIN" --reviewed "$D/score/review.json" > "$D/score-mac.jsonl"
python3 -I -B "$B/pi/discovery.py" report "$D/score" "$D/score-linux.jsonl" "$D/score-mac.jsonl"
python3 -I -B "$B/pi/study.py" archive "$D/score" "$D/score/submissions.json"
cp "$D/refs/controls.csv" "$D/score/controls.csv"
python3 -I -B "$B/pi/measure.py" pair "$D/score"
python3 -I -B "$B/pi/measure.py" check "$D/score"
```

Keep private traces and model credentials out of the published results.
Each model session starts afresh. Repeated sampling can produce different
scripts even with the same prompts, binaries and budgets.

## Repeat the direct instruction follow-up

Use the [separate plan](requested/plan.csv) with the same SDK, binaries,
key file and completed `$D/score` above. The sample command starts **one
paid session**. Run each subsequent slot with a different number and path.
Review every trace and source before packaging. As above, adjust paths
for any boot failures that occurred before the first model call.

```sh
python3 -I -B "$B/pi/study.py" run 1 --requested --sdk "$D/sdk" --key-file "$KEY_FILE" --linux "$D/afdata-linux" --mac "$BIN" --out "$D/direct-01"
```

Once all 12 sessions have been reviewed, use the same grading steps.

```sh
python3 -I -B "$B/pi/discovery.py" prepare "$D/score/requested" "$D"/direct-?? --plan "$B/portable/requested/plan.csv"
bash "$B/linux.sh" --reviewed "$D/score/requested/review.json" > "$D/direct-linux.jsonl"
python3 -I -B "$B/tart_vm.py" --afdata "$BIN" --reviewed "$D/score/requested/review.json" > "$D/direct-mac.jsonl"
python3 -I -B "$B/pi/discovery.py" report "$D/score/requested" "$D/direct-linux.jsonl" "$D/direct-mac.jsonl"
python3 -I -B "$B/pi/study.py" archive "$D/score/requested" "$D/score/requested/submissions.json"
python3 -I -B "$B/pi/measure.py" check "$D/score" --requested
```
