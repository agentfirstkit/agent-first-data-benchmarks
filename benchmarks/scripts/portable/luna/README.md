# Can Luna write shorter scripts that survive changes to the input?

[中文报告](report-zh.md) · [Task scores](scores.csv) · [Scripts](scripts.json) · [Plan](plan.json)

On 28 tasks that passed in all three conditions, GPT-6 Luna wrote a median
of 191 lines with Unix tools and 60.5 lines in each condition offering
afdata. The repeated reminder increased observed use of afdata from
19 to 29 of the 37 portable scripts. The difference in delivered, robust
solutions between the two afdata groups was one task, with four wins and
three losses for reminders. A single sample per task and condition leaves
considerable uncertainty.

| One independent Pi session per task | Unix | Unix + afdata and Skill | Same plus reminders |
| --- | ---: | ---: | ---: |
| Public check passed | 39/41 | 41/41 | 40/41 |
| Portable tasks, original cases only | 28/37 | 33/37 | 34/37 |
| Portable tasks, full primary checks | 28/37 | 32/37 | 34/37 |
| Adapted external tasks, original and changed inputs | 4/4 | 4/4 | 3/4 |
| **Delivered and robust** | **32/41** | **36/41** | **37/41** |
| Total lines across all saved files | 8,011 | 4,569 | 3,249 |
| Median lines | 214 | 68 | 63 |
| Total tokens including cache reads | 14,067,575 | 9,493,993 | 7,945,012 |
| Output tokens | 691,333 | 436,074 | 336,859 |

A shorter solution can still cost more to develop. On the new TSV edit,
Luna wrote 193, 320 and 57 lines respectively and used 169,667, 241,539
and 304,708 tokens. All three passed. Only the reminded solution used
afdata on that task. On the new CSV report the corresponding lengths
were 256, 187 and 83 lines. The Unix script silently produced the wrong
result for quoted input on macOS.

## Inference costs

| All 41 tasks | Unix | With afdata and Skill | Same plus reminders |
| --- | ---: | ---: | ---: |
| Model requests with usage | 746 | 663 | 588 |
| Reasoning tokens | 435,717 | 301,695 | 225,644 |
| Estimated inference cost (USD) | 0.586694 | 0.391717 | 0.324112 |
| Reasoning share included above (USD) | 0.217859 | 0.150847 | 0.112822 |
| Savings against Unix | — | 33.2% | 44.8% |
| Total divided by robust successes (USD) | 0.018334 | 0.010881 | 0.008760 |

On the 28 tasks that all three groups passed, totals were $0.354478,
$0.211758 and $0.191656, a saving of 40.3% and 45.9% over Unix. On the
four external tasks alone, reminders cost more ($0.056795 versus $0.028980)
and delivered one fewer robust script. Each condition measures a single
run per task, including any time the agent chose other tools.

Join [costs.csv](costs.csv) to [scores.csv](scores.csv) by `slot`.
We matched 1,997 metered requests from OpenRouter Analytics to the original
logs, which lacked response IDs. Input, output and cached token counts
uniquely identified 1,995 requests. The two remaining requests had the
same counts and price and fell in distinct session time windows.
We used the [upstream estimate](https://openrouter.ai/docs/cookbook/administration/activity-export.md)
for bring-your-own-key requests before any discounts or credits.
The recorded output rate was $0.50 per million tokens, including
[reasoning](https://openrouter.ai/docs/guides/best-practices/reasoning-tokens).
All attempts count, including three sessions that ran out of tokens.
The figures exclude local execution and grading.

## Conditions and coverage

On 2026-12-29 we used Pi 1.12.0 with `openai/gpt-6-luna` on OpenRouter.
[Assignment](../../pi/robust.py) shuffled the portable tasks with seed
20261229, interleaved external tasks and rotated condition order within
each triple. A new controller session and offline Linux guest with one
CPU and 2 GiB of memory served each slot. We used Apple container, then
Tart for separate macOS grading. Pi could inspect, edit and run the script
in Linux. The macOS results were held out. Parallel sessions shared host
resources. The model never received a hidden verdict.

All groups got the same task, Unix guidance and 33 Unix programs.
Candidates had no Python on PATH. The harness and pinned verifiers use
Python. Both tool conditions added the afdata executable and the same
Skill from this checkout. Pi exposed its description and could read the
body. The third condition also appended the note in [the plan](plan.json)
on each model request. It asked for structured data operations when
appropriate and left the rest to Unix tools or SQL. The study measures
offering the tool with its Skill and the marginal effect of reminders.
There is no binary-only treatment.

- The [portable catalog](../../robust_cases.py) includes all 35 distinct
  tasks in [the existing registry](../../tasks.py), plus CSV reporting and
  TSV editing. The same submitted Bash file had to pass each case on
  Linux 6.18.5 and macOS 26.6.2 with the system Bash. Exit status, complete
  output, byte preservation, retries and invalid-input behavior count.
- The [adoption and log tasks](../public/METHOD.md) and the
  [merge and scheduling tasks](../terminal/METHOD.md) retain the earlier
  pinned data and task-specific tools. We required a single replayable
  Bash file instead of an interactive workspace. Grading ran in separate
  Linux guests. All verifier checks had to pass, including the additional
  merge checks for all users, integer IDs and all required conflicts. These
  four adaptations establish no full-suite or leaderboard score.
- [Public checks](../../pi/exercises.py) tested a successful example, a
  repeat and invalid input on portable tasks. External public checks only
  tested clean execution. Each submission could trigger up to ten repairs
  after feedback in the same session. All 120 submitted scripts passed
  their first public check, so there were no feedback-driven retries.
  At least two distinct file versions were observed in 98 sessions.
  Editor reads and writes plus the last saved file give a lower bound.
- The published study stopped sessions after crossing 1,200,000 Pi tokens, 120 tool calls,
  100 model turns or 600 seconds. Three sessions hit the token limit
  before submission. They count as failed deliveries. We still measured
  and replayed the last saved draft. Accepting such drafts would raise
  only Unix, to 33/41. No slot was replaced.

## What broke under input changes?

Each portable script faced 511 original scenarios, 391 format changes,
511 switches between absolute and relative roots, and 11 YAML boundary
cases across the 37 tasks. A scenario may include more than one invocation.
The 37 reference scripts passed all 1,424 scenarios per platform. Calibration
caught a missing-header error in the reference CSV solution. We fixed
that script and reran the controls with the same cases. The four external
reference solutions passed both versions of their tasks.

| Paired portable checks on the saved files | Unix | Skill | Reminders |
| --- | ---: | ---: | ---: |
| Original scenarios passing on both platforms | 498/511 | 492/511 | 504/511 |
| Original passed, format change failed | 3/385 | 0/383 | 0/390 |
| Original passed, root change failed | 0/498 | 0/492 | 0/504 |
| Additional YAML boundaries passed | 9/11 | 10/11 | 11/11 |
| Exploratory escaped keys, new failures | 8/303 | 8/305 | 0/305 |

The denominator for a new failure includes only eligible original
scenarios that passed on both platforms. In particular, the three
format losses occurred on the same YAML task, which had already failed
another original case. A task pass count alone hides this regression.

The [variant generator](../../robust_cases.py) reverses JSON members at
every depth and changes whitespace while preserving arrays and number
lexemes. JSON Lines retains record boundaries. YAML and TOML get a
comment and CRLF. CSV and TSV columns rotate together with their headers,
with all cells quoted and LF terminators. Expected byte-preserving edits
follow the same transformation. Unchanged input files alone cannot create
a layout trial. After observing early results we also probed 306 cases on
20 tasks using Unicode escapes in JSON keys. The extra losses were all on
`retry_budget`, whose ASCII identifier restriction may be read as a
restriction on spelling. This exploratory check stays outside the primary
score. Requiring it would yield 31, 35 and 37 passes.

[External variants](../../pi/robust_external.py) change JSON presentation
for adoption and merge, reverse records within each log and use CRLF, or
change JSON Lines presentation for scheduling. For the latter we update
only the two expected fixture hashes in the local verifier. It still
checks the files actually returned by the candidate. The original test
and inputs remain pinned. Only the reminded adoption draft failed, scoring
0.9375 on the adoption calculation and 1 on four other metrics.

## Evidence and replay

- [Sessions](sessions.jsonl) record submission status, usage, reviews,
  observed versions and tool counts. Tokens add input, output, cache
  reads and cache writes across turns. Monetary costs depend on provider
  pricing. The 588 reminded requests exclude an aborted turn that
  never reached the request hook.
- [Scores](scores.csv) join by `slot`. `original` requires delivery and
  every original check. `robust` adds all primary variants and diagnostics.
  `extended` adds escaped keys. `saved_original`, `saved_robust`, `linux`,
  `mac` and per-case counts describe saved files even for budget stops.
  `linux` and `mac` cover the original cases only. A blank means the
  measurement did not apply. `lines` counts physical lines, including
  comments, helpers and blank lines. `bytes` measures the entire file.
- [Portable verdicts](cases.jsonl) store every scenario, failed steps and
  separate CLI probes. We probed scripts containing `afdata` in the two
  tool groups on original inputs. `used` requires a successful data
  operation on both systems, excluding discovery, help and shell commands.
  This can include validation and does not establish causal dependence.
  The external tasks have no comparable probe.
- [Portable controls](references.jsonl) and [external evidence](external.jsonl)
  record calibration and verifier results. [Scripts](scripts.json) contains
  untrusted source indexed by slot. Raw transcripts and credentials are
  excluded. Offline checks verify internal consistency and reproduce the
  table from stored evidence. They cannot authenticate a provider response.

From the project root, check the published evidence without an SDK,
model, secret or VM.

```sh
B=benchmarks/scripts
python3 -I -B "$B/pi/robust_results.py" check
```

To regrade, use a new private absolute directory `D` and the macOS
binary `BIN` from the [portable setup](../REPRODUCE.md#regrade-the-saved-scripts-without-a-model).
Review saved files as text. Only run them inside the disposable guests.
Each command below uses a repository entry point.

```sh
umask 077
python3 -I -B "$B/pi/robust_results.py" restore "$D/runs"
python3 -I -B "$B/pi/robust_review.py" controls "$D/references"
python3 -I -B "$B/pi/robust_review.py" package "$D/runs" "$D/candidates"
python3 -I -B "$B/pi/robust_review.py" keys "$D/runs" "$D/keys"
for batch in references candidates keys; do
    bash "$B/linux.sh" --reviewed "$D/$batch/review.json" > "$D/$batch-linux.jsonl"
    python3 -I -B "$B/tart_vm.py" --afdata "$BIN" --reviewed "$D/$batch/review.json" > "$D/$batch-mac.jsonl"
done
python3 -I -B "$B/pi/robust_review.py" summary "$D"/*-linux.jsonl "$D"/*-mac.jsonl
```

For external replay prepare [the two public inputs](../public/README.md#verify-or-repeat)
in `$D/inputs` and [the other two tasks](../terminal/REPRODUCE.md#rebuild-the-environment)
under `$D/terminal`, using that directory as the terminal setup root.
Use the Linux artifact matching [the plan](plan.json). The Linux export
entry point is documented in [Pi setup](../../pi/README.md#run-one-pair).

```sh
bash "$B/pi/run.sh" --robust-external --runs "$D/runs" --inputs "$D/inputs" --root "$D/terminal" --linux "$D/afdata-linux" --out "$D/external" --controls
bash "$B/pi/run.sh" --robust-external --runs "$D/runs" --inputs "$D/inputs" --root "$D/terminal" --linux "$D/afdata-linux" --out "$D/external"
```

## Fresh sampling

New portable runs include [clarified input rules and public checks](../../pi/exercises.py).
Their plans pin the agent prompt and public examples separately from
the original task used to validate the reference scripts. The old study
keeps its original scores. Use a fresh directory for the new wording.

Use a separate directory with the same inputs, Pi SDK, binaries and
a private credential file. `prepare` uses a simulated provider to check
the real Pi tool exposure, reminder and repair loop. Only `sample` makes
paid model requests. Set `KEY_FILE` to the path of the private file.
The published run used 8,192 output tokens per reply and 9 initial slots,
then slots 10 through 123 with up to 12 concurrent workers. Ranges use
`--first` and `--last`.

```sh
bash "$B/pi/run.sh" --robust prepare --max-output-tokens 8192 --token-limit 1200000 --turn-limit 100 --call-limit 120 --timeout-seconds 600 --sdk "$D/sdk" --linux "$D/afdata-linux" --mac "$BIN" --inputs "$D/inputs" --root "$D/terminal" --out "$D/runs"
bash "$B/pi/run.sh" --robust sample --sdk "$D/sdk" --linux "$D/afdata-linux" --mac "$BIN" --inputs "$D/inputs" --root "$D/terminal" --out "$D/runs" --key-file "$KEY_FILE" --workers 12
```

Review, package and grade the new files as above, skipping `restore`.
Collect into a new study directory. For split batches supply every
candidate result file to `--results`. The collector checks identities,
script and binary hashes, complete case coverage and reference outcomes.

```sh
python3 -I -B "$B/pi/robust_results.py" --study "$D/study" collect --runs "$D/runs" --external "$D/external" --results "$D"/candidates-*.jsonl --controls "$D"/references-*.jsonl --keys "$D"/keys-*.jsonl
```

## Compare models on the frozen tasks

Supply the same `--model` value to `prepare` and `sample`, with a separate
private directory per model. The default remains `openai/gpt-6-luna`.
These are the four additional OpenRouter IDs selected for the comparison.

| Model | ID |
| --- | --- |
| Claude Haiku 5.5 | `anthropic/claude-haiku-5.5` |
| Gemma 4 31B IT | `google/gemma-4-31b-it` |
| Gemini Helium | `google/gemini-helium` |
| DeepSeek V4.1 Flash 1214 | `deepseek/deepseek-v4.1-flash-1214` |

Use the same Pi SDK, OpenRouter chat completions endpoint and limits for
every model. Set the limits on `prepare`. The original Luna measurements
above use the published settings.

| Option | What it limits | Published Luna | New plans |
| --- | --- | ---: | ---: |
| `--max-output-tokens` | One model reply, including reasoning | 8,192 | 65,536 |
| `--token-limit` | Sum of Pi token usage over the session | 1,200,000 | 12,000,000 |
| `--turn-limit` | Model replies in the session | 100 | 256 |
| `--call-limit` | Tool calls in the session | 120 | 300 |
| `--timeout-seconds` | Elapsed time in the agent loop | 600 | 1,800 |

The offline check inspects the SDK request before transport. Pi may
reduce the reply allowance when input fills its 262,144-token context.
Use a ceiling supported by all participating models. A larger request
can change which providers are eligible. Check the routes before sampling.

Every request counts its input again, including cached history. Session
thresholds are checked after events, so the last reply can cross a limit.
Monitor both provider charges and OpenRouter credit use during paid runs.
Checkpoints report limits alongside results. Sampling and resuming inherit
the plan's settings. Missing fields in older plans retain their historical
values. Comparisons reject mixed limits. Start fresh directories for all
models when changing limits. Repeating only truncated sessions would bias
the comparison.

If a completion is cut short, Pi asks the agent to inspect its files and
continue in smaller steps once. Another truncation ends that attempt as
`length` before the next public check. The ten repair rounds apply to
complete submissions. Keep non-deliveries separate from incorrect scripts.

For example, set `MODEL` to a row above and `RUNS` to a fresh private path
such as `$D/haiku/runs`. Use a separate path for each model.

```sh
bash "$B/pi/run.sh" --robust prepare --model "$MODEL" --sdk "$D/sdk" --linux "$D/afdata-linux" --mac "$BIN" --inputs "$D/inputs" --root "$D/terminal" --out "$RUNS"
bash "$B/pi/run.sh" --robust sample --model "$MODEL" --sdk "$D/sdk" --linux "$D/afdata-linux" --mac "$BIN" --inputs "$D/inputs" --root "$D/terminal" --out "$RUNS" --key-file "$KEY_FILE" --workers 3
```

If a provider fails, the sampler stops taking new slots and drains active
guests. After the sampler exits and access is restored, repeat the sample
command with `--resume`. It skips completed attempts, including budget and
output limits. It archives a confirmed provider interruption under
`$RUNS/interrupted` before starting that slot in a new session. The
replacement has a fresh budget. Preserve the interrupted usage separately.
An ambiguous or active session cannot be replaced automatically.

Review the saved scripts as text before packaging. The batch command
includes the escaped-key probe in the clean replay. It verifies matching
plans and selects finished portable files across models. For later
batches add `--previous` followed by the earlier review manifests.
Run the external grader separately per model with `--runs "$RUNS"` and
`--out "$(dirname "$RUNS")/external"`. Use the frozen control results
when comparing checkpoints. Credentials and raw session logs stay private.
Where available the controller records the provider's response ID for
per-request billing checks. The exported evidence omits that identifier.

```sh
python3 -I -B "$B/pi/robust_review.py" batch "$D"/*/runs "$D/batch1"
bash "$B/linux.sh" --reviewed "$D/batch1/review.json" > "$D/batch1-linux.jsonl"
python3 -I -B "$B/tart_vm.py" --afdata "$BIN" --reviewed "$D/batch1/review.json" > "$D/batch1-mac.jsonl"
python3 -I -B "$B/pi/robust_progress.py" --runs "$D"/*/runs --grades "$D"/batch*-*.jsonl --out "$D/progress.csv"
```

The checkpoint keeps every planned slot. Compare completed triples on
the same tasks across models. An interrupted or pending assignment has
no score. The full study verifier still requires all 123 slots per model.

## Compare ten tasks with a cost limit

For a fresh run, freeze a USD allowance per task and condition. The first
ten tasks in the original seeded order give 30 sessions per model. All
models use that same prefix. Use a separate private directory per model.

```sh
bash "$B/pi/run.sh" --robust prepare --model "$MODEL" --sdk "$D/sdk" --linux "$D/afdata-linux" --mac "$BIN" --inputs "$D/inputs" --root "$D/terminal" --out "$RUNS" --slot-budget-usd 0.02 --task-count 10
bash "$B/pi/run.sh" --robust sample --model "$MODEL" --sdk "$D/sdk" --linux "$D/afdata-linux" --mac "$BIN" --inputs "$D/inputs" --root "$D/terminal" --out "$RUNS" --key-file "$KEY_FILE"
```

The controller runs one session at a time for a model. At the end of
**every model reply**, including a tool call, it checks OpenRouter charges
plus the BYOK upstream estimate before continuing. When Pi confirms the
stream contains complete provider accounting, the controller uses it
immediately and reconciles the generation receipts before the next slot.
Otherwise the turn waits for its receipt. The SDK's catalog estimates
never authorize another request. Missing or inconsistent billing information
stops sampling. Only receipt lookups are retried. The controller saves receipts
under `$RUNS/receipts` and counts earlier charges again when reconstructing
the balance after an interruption. Use an owner-only inference key file.

Public feedback can trigger as many repairs as the budget permits. There
is no fixed number of repairs, model turns, tool calls or cumulative
tokens. The single-reply ceiling, truncation handling and wall-clock
timeout still apply. Published runs retain their original ten-repair rule.

These are post-reply stopping thresholds. A final submission exactly at
the limit can qualify. An overrun counts in full and fails the session.
The example also stops new requests for the model at $0.60 across all
30 sessions. **The last reply can exceed either threshold.** Sessions
without remaining funds count as failures. These checks cannot guarantee
a maximum invoice.

Grade the saved files as above, including the escaped-key cases. Run the
accounting command below without `--key-file`. Monetary plans produce
`sessions.csv` and `comparison.csv`. The latter reports strict passes,
their mean cost (`mean_passed_usd`) and failed spend (`failed_usd`) separately.
The mean is blank when nothing passed. For the same tasks in all three
conditions of one model, use `common_passed` and `common_mean_passed_usd`.
Only complete groups with at least 90% strict passes qualify for a cost
ranking. The historical study below used a different measure.

## Compare inference costs at equal coverage

For new runs with response IDs, use the inference key that made the
requests to read their [generation receipts](https://openrouter.ai/docs/api/api-reference/generations/get-request-%26-usage-metadata-for-a-generation).
Run this before the key expires. The command makes no model calls. It
caches accounting fields in the private output directory. Omit `--key-file`
to recompute offline. Historical logs without IDs cannot use this command.

```sh
python3 -I -B "$B/pi/robust_costs.py" --runs "$D"/*/runs --grades "$D"/batch*-*.jsonl --out "$D/accounting" --key-file "$KEY_FILE"
```

- `sessions.csv` links fees, token usage, script size and correctness for
  each session. Include charged replies from interrupted attempts in the
  same slot. A missing receipt or mismatched token count stops the report.
- `savings.csv` compares each model and the pooled cost against Unix.
  Each task needs all three conditions scored for every model. The pooled
  result weights expensive models more heavily. Read the per-model rows
  alongside it. Negative savings mean the condition cost more.
- `total_usd` adds OpenRouter charges and the upstream estimate for BYOK
  requests. Provider discounts and credits can change the invoice. For text
  routes that bill reasoning at the output rate, `reasoning_estimate_usd`
  is the reasoning share of each reply's completion cost, already included
  in the total. Check this pricing assumption before adding a new route.
- `usd_per_success` divides total cost, including failed attempts, by the
  number of robust successes. `paired_saved_percent` restricts the comparison
  to tasks where both the tested condition and Unix passed for the same
  model. Their counts appear in `both_passed`. An undefined ratio is blank.
  Compare `extended` separately to check sensitivity to escaped JSON keys.
