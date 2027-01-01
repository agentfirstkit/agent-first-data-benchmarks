# Check or repeat the two Terminal-Bench trials

Use the root of the Agent-First Data checkout. The [plan](plan.csv)
assigns one row per new Pi session. [Review](review.csv) records human
judgments from commands and call outcomes. [Receipts](results.jsonl)
contain no submitted programs, upstream fixtures or model messages.

## Offline checks

```sh
python3 -I -B benchmarks/scripts/pi/terminal_results.py
bash scripts/test.sh scripts
```

These check the assignment, scores, prompts, call records and denominators.
They cannot reconstruct the private traces from digests.

## Rebuild the environment

Use an empty, private, absolute directory `D`, the Pi SDK, `KEY_FILE` and the
Linux binary from [Pi setup](../../pi/README.md#run-one-pair). This adaptation
uses an arm64 Linux guest with CPython 3.13, `rust:1.100.1-trixie`, one CPU
and 2 GiB of memory. The host needs `uv`. The script selects the repository
runtime. The reported run used Apple container.

```sh
umask 077
R=benchmarks/scripts/pi/run.sh
bash "$R" --terminal --root "$D" prepare
bash "$R" --terminal --root "$D" controls multi-source-data-merger
bash "$R" --terminal --root "$D" controls llm-inference-batching-scheduler
```

The controller downloads the [pinned inputs](inputs.json) and builds offline
dependency archives. Review the downloaded scripts before the control runs.
Only the control receives the upstream solution. Only the grading guest
receives the tests. The original Python test modules run under pytest 8.4.1.
We omit upstream network installation and telemetry. The merge verifier
uses pandas 2.3.3 and pyarrow 22.0.0. The reference uses those versions too.

## Live sampling

The following command makes **paid OpenRouter requests**. It runs the first
slot. Change the slot and the log filename together for each remaining row.
Never reuse a trial directory. Each execution uses a clean guest with no
network or host mounts. Limit concurrency to fit available memory.

```sh
bash "$R" --terminal --root "$D" run 1 --sdk "$D/sdk" --linux "$D/afdata-linux" --key-file "$KEY_FILE" > "$D/trial-01.log" 2>&1
```

The three arms share the [Bash inventory](../../profiles.py) and a per-task
tool. DuckDB CLI 1.5.4 reads and writes Parquet. The `plan-metrics` command
runs only the published cost model over the two plans. Both agent groups
with afdata get the same JSON and JSON Lines introduction. The requested
group also receives one explicit instruction in the system prompt. See
[the exact guidance](../../pi/terminal_tasks.py). No Skill is loaded.

Pi 1.12.0 has 10 minutes, 40 turns, 50 tool starts, 1.2 million cumulative
tokens and 8,192 tokens per response. It can resume once after a length
cutoff. The controller exports only the required filenames, including both
post-session request files in the scheduling task. The interactive editor
has a 64 KiB limit. The binary exporter handles up to 8 MiB per file.
The PATH restriction can be bypassed. Review for forbidden interpreters
and inspect which operations fed the final outputs before assigning use.

## Regrade or replay without model calls

```sh
bash "$R" --terminal --root "$D" grade 6
bash "$R" --terminal --root "$D" replay 6 original --reviewed --linux "$D/afdata-linux"
bash "$R" --terminal --root "$D" replay 6 without --reviewed --linux "$D/afdata-linux"
bash "$R" --terminal --root "$D" replay 6 layout --reviewed --linux "$D/afdata-linux"
```

Review the private trace first. Replays execute the fixed Bash and file
writing actions of successful sessions in a fresh offline guest. There is
no adaptive model in these checks. `without` omits the CLI. `layout` reverses
each request object's key order and removes separator spaces while preserving
every parsed value. The upstream verifier pins the original input hashes.
For this variant compare the two output hashes and the two request ID
multisets separately. Keep the official results unchanged.

The post-hoc reader comparison used `--trace` to substitute one reviewed
Bash request, first with the final scheduler unchanged, then with only the
field reader changed. Its [diagnostics](diagnostics.json) are separate
from live scores. Private actions and benchmark solutions are excluded.

When exporting a repeat, use a separate checkout or copy, review every
slot into a fresh `review.csv`, and keep the published results intact.
`python3 -I -B benchmarks/scripts/pi/terminal_results.py --export "$D"`
creates a new `results.jsonl` and refuses to overwrite existing receipts.

## Compare reminder frequency

The [reminder study](reminders/README.md) reuses only the six
`portable_afdata` slots. Keep the same inputs, executable and tools. The
original trial files can stay in place. Each mode gets its own directory.
The following checks read the public results or exercise Pi offline.

```sh
python3 -I -B benchmarks/scripts/pi/terminal_results.py --reminders
bash "$R" --sdk "$D/sdk" --preflight --arm portable_afdata --reminder each
```

For new **paid sessions**, run slots 2, 3, 7, 10, 17 and 18 once with
`--reminder once` and once with `--reminder each`. The exploratory
`--reminder example` condition covers slots 2, 10 and 18 only. These slot
numbers refer to [plan.csv](plan.csv), counting from one after the
header. A sample command for slot 18 follows.

```sh
mkdir -p "$D/reminder-each"
bash "$R" --terminal --root "$D" run 18 --reminder each --sdk "$D/sdk" --linux "$D/afdata-linux" --key-file "$KEY_FILE" > "$D/reminder-each/trial-18.log" 2>&1
```

Use the matching mode and a two-digit slot number in the log path.
Review all tool calls, including interpreter use, and record the verdicts
in a fresh copy of [review.csv](reminders/review.csv). Run `original` and
`without` on each compliant pass. Include complete schedules that missed
only the performance test and add `layout` for scheduling. For example,
after reviewing slot 18, run the following without contacting the model.

```sh
bash "$R" --terminal --root "$D" replay 18 original --reminder each --reviewed --linux "$D/afdata-linux"
bash "$R" --terminal --root "$D" replay 18 without --reminder each --reviewed --linux "$D/afdata-linux"
bash "$R" --terminal --root "$D" replay 18 layout --reminder each --reviewed --linux "$D/afdata-linux"
```

In a separate working copy with the completed review and no existing
`reminders/results.jsonl`, add `--reminders` to the export command above.
It checks the number and order of payload events against the Pi turns,
the note digest, the shared instructions and the replay trace digests.
Raw provider payloads, private tool logs and solutions stay local.
