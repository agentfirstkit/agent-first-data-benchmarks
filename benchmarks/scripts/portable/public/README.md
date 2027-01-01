# Two external checks with Pi

**All six pairs agreed on full success or failure.** A real external
verifier can still reveal a difference between valid JSON and an accurate
report. It can also show when an ordinary pipeline is enough.

We chose one task from the [public Skill2Env corpus](https://hub.harborframework.com/orgs/skill2env/datasets/skill2env)
and one from [Terminal-Bench 2.1](https://github.com/harbor-framework/terminal-bench-2-1).
Each model got one fresh session per task and environment. The agent produced
the requested files in an offline Linux workspace. We then copied just the
deliverables to a fresh guest for the upstream checks.

U offers Bash and Unix programs. A adds afdata and the short introduction
from the [paired study](../METHOD.md). See the [method and adaptations](METHOD.md),
[12 assigned sessions](plan.csv), [input digests](inputs.json) and
[per-metric results](results.json), including the four calibration runs.

| Model | Skill2Env U | Skill2Env A | Log summary U | Log summary A |
| --- | ---: | ---: | ---: | ---: |
| GPT-6 Luna | 0.9875 | 0.9875 | 1 | 1 |
| DeepSeek V4.1 Flash 1214 | 1 | 1 | 1 | 1 |
| Gemma 4 31B IT | 0.7625 | 0.9125 | 0 | 0 |
| **All checks passed** | **1/3** | **1/3** | **2/3** | **2/3** |

## What the scores mean

- **Channel adoption report.** The task requires querying a local service,
  retaining evidence, computing shares and trends, and citing the evidence
  in a JSON report. The table gives equal weight to each of the five
  upstream metrics. Both Luna reports lost one of 16 arithmetic checks.
  The percentage-point gap was rounded more than the verifier's absolute
  tolerance of `1e-9` allows. Even with 15/16 on arithmetic and four
  perfect metrics, this misses full credit. Gemma scored 13/16 for
  arithmetic in both arms. Scope and caveats rose from 0 to 0.75.
- **Dated logs.** Both upstream tests must pass, including CSV order and
  counts. Every session produced a CSV. Both Gemma outputs failed.
- **Observed use.** In the report task, Luna used afdata to inspect types
  and values. DeepSeek checked the report and used literal replacement.
  Gemma never called afdata, so its partial score difference cannot be
  credited to a command. No log session used afdata. These are observations
  from reviewing tool traces. Only the [script study](../README.md) has
  runtime call probes and fault injection.

## What this pilot can establish

The two references scored one throughout and both empty submissions scored
zero. Calibration exposed two mistakes before sampling. The verifier needed
permission to install test files in its own guest. The mock also recorded
the physical project root, so a symlink to the workspace broke the workflow
check. We provisioned the specified directories directly and retained the
original tests.

We used Pi 1.12.0 and the same OpenRouter models and budgets as the paired
study. Sessions ran in plan order within each task, with the two queues
running concurrently. Both arms used Apple container and the same
`rust:1.100.1-trixie` Linux image. The report used 2 CPUs and 4 GB, the
log task 1 CPU and 2 GB. Python ran only the controller and upstream
infrastructure, including the mock. The PATH restriction has limits.
Pi's shared tool description still referred to two workspaces. The task
specified Linux and the controller returned only Linux results.
DeepSeek inspected the installed mock in U and included an unavailable
Node command in a shell request. Gemma invoked `/bin/bash` by absolute
path on the U log task. We retained every slot.

These two selected examples test the adapted workflow. Sampling a broader
set before looking at results would be necessary to measure transfer.
The [paper](https://arxiv.org/html/2612.31936v1#S3.SS5) describes S2EBench
as a separate 79-task evaluation. The [project page](https://yifanzhang-pro.github.io/Skill2Env/)
describes that evaluation as private. This pilot uses public tasks only,
with no training or official leaderboard submission.

## Verify or repeat

Run from the Agent-First Data root. This command checks the published plan,
guidance, prompt consistency, scores and controls offline. The public
receipts contain hashes and counters. Regrading the original outputs would
also require the private artifacts.

```sh
python3 -I -B benchmarks/scripts/pi/public_results.py
```

To sample again, use an empty private absolute directory `D`, the
[Pi setup](../../pi/README.md#run-one-pair), a local Linux image and
[Harbor](https://github.com/harbor-framework/harbor). Review the pinned
upstream files before execution. The controller downloads the log task
from the pinned revision if it is missing and checks all digests.

```sh
B=benchmarks/scripts
umask 077
mkdir -p "$D/inputs" "$D/public-runs"
uvx --from harbor==0.31.0 harbor download skill2env/task_eas-update-insights_myqi64cq@1 -o "$D/s2e"
ln -s "$D/s2e/task_eas-update-insights_myqi64cq" "$D/inputs/adoption"
bash "$B/pi/run.sh" --public --inputs "$D/inputs" controls > "$D/controls.jsonl"
```

The command below makes **paid model requests** for slot 1. Set `KEY_FILE`
to a private file on the controller. Repeat with the remaining 1-based
indices and matching two-digit directories and sibling logs. Review each
trace for the programs invoked and any attempts to bypass the restrictions.

```sh
bash "$B/pi/run.sh" --public --inputs "$D/inputs" run 1 --sdk "$D/sdk" --linux "$D/afdata-linux" --key-file "$KEY_FILE" --out "$D/public-runs/trial-01" > "$D/public-runs/trial-01.log" 2>&1
```

Export only the receipts after all 12 sessions have ended.

```sh
python3 -I -B "$B/pi/public_results.py" --export "$D/public-runs" "$D/controls.jsonl" "$D/results.json"
```
