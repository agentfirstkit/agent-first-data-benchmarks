# How many correct scripts can an agent deliver on a fixed budget?

[中文方案](protocol-zh.md) · [Task order, model IDs and budgets](study.json) · [Earlier ten-task results](../budget/README.md)

Use this plan to reproduce the registered fixed-budget study. For new
afdata comparisons, follow the [agent benchmark standard](../../README.md#new-agent-benchmarks)
and supply a separate study file to the same runner.

This protocol measures what changes when the same model gets afdata
and its Skill. Each model starts with Unix tools. The main comparison
also measures a reminder on each model request. Both studies cover
all 41 tasks. Report the two budgets separately.

| Study | Models | Conditions | USD per task and condition | Sessions | Nominal USD |
| --- | ---: | --- | ---: | ---: | ---: |
| Main | 6 | Unix, Skill, Skill with reminders | $0.02 | 738 | $14.76 |
| Supplement | 3 | Unix, Skill | $0.20 | 246 | $49.20 |

The main study includes GPT-6 Luna, Claude Haiku 5.5, Gemini 3.5 Flash
Lite, DeepSeek V4.1 Flash 1214, Qwen4 35B A3B and Gemma 4 31B. The
supplement includes Gemini Helium, Claude Sonnet 5.6 and GPT-6.2 Sol.
Each assignment gets one independent Pi session. Condition order rotates
across tasks. Use the exact routes in the plan. Preserve missing results
if a route is unavailable.

## Outcomes

Pi can inspect, write and test its Bash script in a disposable Linux
guest. Candidate programs have no Python. The [public examples](../../pi/exercises.py)
allow repairs in the same session while the budget lasts. Hidden results
never return to the agent. All conditions get the same task and public
examples. The Skill condition adds both the executable and the Skill.
The reminder condition also suggests using afdata where appropriate.
Read access and observed afdata operations are separate measurements.

- For [37 portable tasks](../../robust_cases.py), the same submitted
  file must pass every original and applicable variant on Linux and
  macOS. Checks include layout, paths, escaped JSON keys, repeat execution
  and preservation of files on invalid input.
- For [two public tasks](../public/METHOD.md) and [two more adaptations](../terminal/METHOD.md),
  require all checks on both original and changed inputs in Linux guests.
  These results apply only to the adaptations.
- A strict pass (`extended`) requires delivery within budget and every
  check above. A working draft alone earns no pass. An unfunded assignment
  counts as a failure at zero incremental cost. Interruptions and missing
  grades remain visible pending resolution.

Each model uses its provider's default reasoning policy. The request
ceiling is 65,536 output tokens with a 30-minute session timeout. Check
spending **after every model reply**. The controller counts OpenRouter
charges plus estimated upstream BYOK charges and reconciles receipts.
Reasoning cost is included once. Credits, tax, discounts and local compute
are outside the comparison. A submission exactly at the limit can pass.
Overruns count in full and fail the session. New requests for a model
also stop at $2.46 in the main study or $16.40 in the supplement.
**A reply can cross either limit. The nominal totals are not invoice caps.**

Report pass rate and cost in separate columns for each condition.
The cost pair shows the mean cost of strict passes and the actual spend
on all matched assignments, including failures. The second table keeps
Unix in its original units. Calculate each other value as
(condition / Unix − 1) × 100 before rounding. A zero baseline or missing
mean gives an undefined change. Passing tasks can differ between groups.
Only compare savings at 90% reliability when all compared conditions
reach **37/41**. Use `common_passed` and `common_mean_passed_usd` for the
tasks passed by every condition of that model. These subsets differ
between models. One sample per assignment cannot establish stability.

## Provider routing

The original cohorts use the [provider registry](providers.json).
A separate study can specify a top-level `providers` object covering every
registered model. A nonempty string pins one OpenRouter provider without
fallbacks. An explicit JSON `null` leaves that model on default OpenRouter
routing. Missing entries are errors. The model ID stays fixed in either case.

Preparation checks the SDK payload offline and writes the requested route
to `upstream.json`. New receipt caches also retain `provider_name` when
the router supplies it. Keep the actual provider distinct from the request
policy, especially for older receipts without this field. Keep existing runs
intact when changing a route. Compare costs using the actual per-reply charges.

## Prepare without a model call

Run from the project root. Use an absolute private directory `D`,
the macOS executable `BIN`, the [portable guest setup](../REPRODUCE.md#regrade-the-saved-scripts-without-a-model),
[Pi 1.12.0 and the Linux binary](../../pi/README.md#run-one-pair),
[public inputs](../public/README.md#verify-or-repeat) in `$D/inputs` and
[terminal inputs](../terminal/REPRODUCE.md#rebuild-the-environment) under
`$D/terminal`. Use only the setup steps from those guides. Keep the same
checkout, SDK, inputs, binaries and Skill throughout the study.

Repeat this example for each model with its registered ID, cohort
directory and a unique local directory name. Preparation uses a simulated
provider. It freezes the full plan even for an initial ten-task run.

```sh
B=benchmarks/scripts
GROUP="$D/supplement"
MODEL=google/gemini-helium
RUNS="$GROUP/helium/runs"
bash "$B/pi/run.sh" --robust prepare --study "$B/portable/agent-cost/study.json" --model "$MODEL" --sdk "$D/sdk" --linux "$D/afdata-linux" --mac "$BIN" --inputs "$D/inputs" --root "$D/terminal" --out "$RUNS"
```

After preparing all models in a cohort, check alignment before sampling.
The progress checker compares binary and Skill hashes and reference
inputs with the [calibrated controls](../luna/README.md#evidence-and-replay).
A different build needs its own validated controls.

```sh
python3 -I -B "$B/pi/robust_progress.py" --runs "$GROUP"/*/runs --out "$GROUP/preflight.csv"
```

## Sample with a paid model

Use an owner-only inference key file `KEY_FILE` outside the run tree.
For the supplement, start with slots 1–6 per model, then 7–20 after
checking the first receipts. Together these cover the first ten tasks
and cost a nominal $12 across the three models, including $3.60 for the
first three tasks. This prefix deliberately includes CSV and TSV. It is
a checkpoint, ineligible for ranking. Continue with slots 21–82 in the
same directories. The main study uses slots 1–123 per model.

```sh
FIRST=1
LAST=6
bash "$B/pi/run.sh" --robust sample --model "$MODEL" --sdk "$D/sdk" --linux "$D/afdata-linux" --mac "$BIN" --inputs "$D/inputs" --root "$D/terminal" --out "$RUNS" --key-file "$KEY_FILE" --first "$FIRST" --last "$LAST"
```

Run slots in order with one worker per model. On a confirmed provider
interruption, reconcile receipts and repeat the range with `--resume`.
Completed assignments stay closed. Archived interrupted attempts consume
the same allowance. Changes to conditions or inputs require a new run.
The [earlier pilot](../budget/README.md) used a different prefix and
wording. Its sessions never enter this study. Some tasks contributed to
tool and prompt development, so the suite includes familiar cases.

## Grade and retain each checkpoint

Review saved programs as untrusted text. Run them only in disposable
guests. For each model grade the sampled external slots using the same
`FIRST` and `LAST` as for sampling. The checker uses existing reference
verdicts for the original and modified inputs.

```sh
bash "$B/pi/run.sh" --robust-external --runs "$RUNS" --inputs "$D/inputs" --root "$D/terminal" --linux "$D/afdata-linux" --out "$(dirname "$RUNS")/external" --first "$FIRST" --last "$LAST"
```

Package the completed portable scripts once per cohort. For later batches
use a new directory and append `--previous` followed by all earlier
`review.json` paths to the batch command. Preserve every manifest and
both platform outputs. Skip guest replay for an empty manifest.

```sh
P="$GROUP/batch01"
python3 -I -B "$B/pi/robust_review.py" batch "$GROUP"/*/runs "$P"
bash "$B/linux.sh" --reviewed "$P/review.json" > "$P-linux.jsonl"
python3 -I -B "$B/tart_vm.py" --afdata "$BIN" --reviewed "$P/review.json" > "$P-mac.jsonl"
```

Use a fresh snapshot path for each checkpoint. Supply all models of
one cohort and all its grade files. Omit `--grades` when no portable
files needed grading. These commands use cached receipts.

```sh
SNAPSHOT="$GROUP/results-10"
python3 -I -B "$B/pi/robust_costs.py" --runs "$GROUP"/*/runs --grades "$GROUP"/batch*-*.jsonl --out "$SNAPSHOT"
python3 -I -B "$B/pi/robust_costs.py" --check "$SNAPSHOT"
python3 -I -B "$B/pi/robust_tables.py" "$SNAPSHOT/comparison.csv"
```

- `progress.csv` retains every slot. Only tasks scored for every model
  and condition enter `sessions.csv`. Check for 738 main rows or 246
  supplement rows before reporting full results. A partial table shows
  only matched tasks and their costs.
- `plans.json` preserves the frozen model plans and input fingerprints.
  `sessions.csv` retains verdict counts, script hashes and sizes, usage,
  repairs and receipt-based charges including reasoning. `comparison.csv`
  holds group totals and matched success statistics. `tables.md` and
  `tables-zh.md` contain both tables. Use a separate `results-41`
  snapshot for the final report.
- The export checks itself. Repeat `--check` on a saved snapshot without
  access to the provider or raw logs. It verifies coverage, charges and
  verdict counts and reconstructs the group data and both table files.
  This checks consistency. It cannot authenticate a provider receipt.
- Retain scripts, transcripts, grade batches, interrupted attempts and
  individual receipts privately. Keep credentials separate. Review the
  exported evidence before publication. Exclude provider response IDs
  and raw logs. The [historical tables](../budget/README.md#regenerate-the-two-tables-offline)
  illustrate offline reconstruction.
