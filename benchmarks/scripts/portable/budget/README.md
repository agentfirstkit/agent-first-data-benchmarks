# What did a correct script cost under a two-cent budget?

Five models faced the same ten tasks on 2026-12-29. No condition
reached 9/10. These observations cannot establish savings at 90% reliability.
The [registered 41-task comparison](../agent-cost/README.md) uses revised
questions, a new order and separate budgets. These ten tasks keep their
original verdicts.

[中文报告](report-zh.md) · [Session scores and costs](sessions.csv) · [Group results](comparison.csv)

## Pass rates and costs

Costs show mean cost of passing sessions / group spend in USD. A dash means no passes. Spend includes failures and estimated BYOK charges.

| Model | Unix pass rate | Unix cost | Skill pass rate | Skill cost | Reminders pass rate | Reminders cost |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Claude Haiku 5.5 | 40% (4/10) | $0.00992 / $0.15567 | 40% (4/10) | $0.00907 / $0.14949 | 30% (3/10) | $0.01160 / $0.15462 |
| DeepSeek V4.1 Flash 1214 | 70% (7/10) | $0.01319 / $0.14391 | 60% (6/10) | $0.01113 / $0.13239 | 80% (8/10) | $0.01009 / $0.10730 |
| GPT-6 Luna | 40% (4/10) | $0.01188 / $0.13131 | 70% (7/10) | $0.01187 / $0.10962 | 80% (8/10) | $0.00679 / $0.09512 |
| Gemini Helium | 0% (0/10) | — / $0.25242 | 0% (0/10) | — / $0.19123 | 0% (0/10) | — / $0.17148 |
| Gemma 4 31B | 0% (0/10) | — / $0.09999 | 0% (0/10) | — / $0.11119 | 10% (1/10) | $0.01169 / $0.16662 |

## Change from Unix within each model

Unix retains its original values. A negative cost change means lower spending. A dash marks an undefined change.

| Model | Unix pass rate | Unix cost | Skill pass rate change | Skill cost change | Reminders pass rate change | Reminders cost change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Claude Haiku 5.5 | 40% (4/10) | $0.00992 / $0.15567 | 0% | −8.58% / −3.97% | −25% | +16.87% / −0.67% |
| DeepSeek V4.1 Flash 1214 | 70% (7/10) | $0.01319 / $0.14391 | −14.29% | −15.59% / −8% | +14.29% | −23.44% / −25.44% |
| GPT-6 Luna | 40% (4/10) | $0.01188 / $0.13131 | +75% | −0.11% / −16.52% | +100% | −42.88% / −27.56% |
| Gemini Helium | 0% (0/10) | — / $0.25242 | — | — / −24.24% | — | — / −32.06% |
| Gemma 4 31B | 0% (0/10) | — / $0.09999 | — | — / +11.2% | — | — / +66.64% |

Compute each change as (condition / Unix − 1) × 100 before rounding.
For Luna the change from 4/10 to 7/10 is +75%. The successful tasks
can differ. Only three Luna tasks, two Haiku tasks and five DeepSeek
tasks passed in all three conditions. See `common_mean_passed_usd` in
the group data for those narrower comparisons.

We scheduled 150 sessions and started 138. Of the attempts, 50 exhausted
their allowance and 36 submitted a script that failed hidden checks.
Only 52 passed every check. The remaining 12 assignments had no funds
left when their turn came. They count as failures at zero cost.

Failed assignments cost $1.62516 (74.8% of all spending).
The total includes $0.76141 in OpenRouter charges and $1.41096 in
estimated upstream BYOK charges. One assignment reached $0.064416
before the controller could stop it.

Of the 52 successes, 24 cost at most $0.01 and 40 cost at most $0.015.
The remaining 12 needed more than $0.015 in these runs. In 10 of the 15
groups, at least two submitted scripts already failed hidden checks.
Even solving every unsubmitted task would leave those groups below
9/10 if the submitted scripts stayed the same.

## Where the allowance mattered

- **GPT-6 Luna** passed eight tasks with reminders. In another session
  (dispatch) it had a working draft at $0.02017. The draft passed all
  replay cases but the session stopped before submission. Its other
  over-budget draft in this condition failed replay.
- **Gemini Helium** used up its budget after six attempts per condition.
  Each reached the stop threshold within three or four replies, before
  saving a script. We learned little about its ability to solve these
  tasks on a larger budget.
- Across models, 14 submitted scripts passed the primary checks but
  failed with escaped JSON keys. Once the public check succeeded, Pi
  never received the hidden verdict. More money alone would give these
  agents no further feedback.

## Sensitivity to the task wording

Of 88 submissions, 66 passed the original cases, and all 66 passed the
ordinary variants. Only 52 also handled escaped keys. Ten of these 14
losses came from [retry_budget](../../portable.py). It requires ASCII
identifier keys but leaves room for ambiguity about whether the restriction
applies before or after JSON decoding. For example, `"active"` and
`"\u0061ctive"` decode to the same name. Dropping just that task’s
escaped-key checks would move DeepSeek with reminders from 8/10 to 9/10.
It would be the only qualifying group. We kept the original strict rule.

We detected successful afdata operations on both platforms in six scripts
with the Skill and ten with reminders, including saved drafts. The conditions
measure access and prompting. A passing script could use Unix tools alone.

## Why two models struggled

- **Gemini Helium** billed 32,912 reasoning tokens out of 39,562 output
  tokens. Its [standard output price](https://cloud.google.com/model-garden/pricing)
  was $7.50 per million, 15 times the [Luna rate](https://openrouter.ai/openai/gpt-6-luna).
  Reproducing the Pi request offline showed no explicit reasoning effort.
  The historical receipts cannot identify the provider's actual effort.
- **Gemma 4 31B** exhausted its allowance 13 times. Of 17 submissions,
  14 failed original cases, including eight that changed files on invalid
  inputs. Two more failed only with escaped keys. No recorded Skill reads
  occurred. The only strict pass used afdata on both systems. This study
  did not isolate parameter count.

## Method

We used the first ten tasks in the [seeded order](../luna/plan.json),
one independent Pi session per model, task and condition. All three
conditions included the same Unix tools and excluded Python for candidate
scripts. Both tool conditions offered afdata and its Skill. The last
also included a reminder in each request. The agent could choose other
tools. The sample includes no dedicated CSV or TSV task.

Nine tasks required one Bash script to pass on Linux and macOS, including
the applicable variations of layout, paths, diagnostics and JSON key
escaping. Five tasks had escaped keys. We reused the verified [reference
checks](../luna/references.jsonl) and ran both input layouts of the
adapted adoption task on Linux. This stricter score differs from the
primary endpoint in the [41-task study](../luna/README.md).

The limit was $0.02 for each task and condition and $0.60 across each
model’s 30 assignments. We checked **after** each model reply. A final
reply could cross either threshold. A submission exactly at the limit
could qualify. We charged all overruns in full. A correct draft alone
earned no pass. The per-reply ceiling was 65,536 tokens with a 30-minute
session timeout and no repair count limit. Follow the [sampling and
grading instructions](../luna/README.md#compare-ten-tasks-with-a-cost-limit)
for the flags, prior inputs and two-platform replays. The session file
lists the exact model IDs.

We used complete OpenRouter usage data from generation receipts or,
when available, from the final stream chunk reconciled against the same
receipts. One interrupted Luna Unix attempt on reports incurred $0.00867
before its receipt became available. Its replacement had only the
remaining allowance. That assignment ultimately exceeded the limit.
A rounding discrepancy on Gemma was reconciled without resampling.
All costs combine OpenRouter charges and upstream BYOK estimates before
discounts and credits. Reasoning costs are already included.

New runs use [clarified questions and a public escaped-key check](../../pi/exercises.py).
Their plans record the prompt and public example hashes. The published
scores above retain the original wording and verdicts.

## Reading the data

- Within each model and condition, sum `total_usd` where `extended` is
  one to obtain `passed_usd`. Divide by `passed` for `mean_passed_usd`.
  `failed_usd` sums only the other rows. `common_mean_passed_usd` uses
  the intersection of successful tasks within that model. A mean with
  no observations is blank. `qualified` tracks the 90% threshold.
- In the session file, `extended` is the strict result. `robust` omits the
  extra escaped-key checks. `saved_robust` scores the retained draft,
  even if the agent never delivered it. The `keys` columns show how many
  applicable cases passed on both systems. `used` records successful
  afdata data operations observed during both platform replays.
  A blank means there was no file or the probe did not apply.
- `linux` and `mac` cover the original cases on each platform.
  The case counts, `lines` and `bytes` apply to the last saved file,
  including unsubmitted drafts. `tokens` includes cache reads and writes.
  The [Chinese report](report-zh.md) breaks down reasoning usage and
  cost by model.
- Each of these ten tasks was sampled once per condition. The table
  describes this fixed workload and budget. It does not establish a
  general model ranking or predict success under a higher limit.

## Regenerate the two tables offline

From the project root, run the following command. Omit `--language en`
for Chinese. The [offline tests](../../pi/test_discovery.py) reconstruct
both tables from the 150 session records and compare them with this report.

```sh
B=benchmarks/scripts
python3 -I -B "$B/pi/robust_tables.py" "$B/portable/budget/comparison.csv" --language en
```
