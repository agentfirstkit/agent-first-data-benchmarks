# 41 — `adoption`

- **Scope:** `ext` · **Strict pass:** 3/3 → **2/3** · **Paired cost change:** **237.1%** · **Mean lines:** 336.5 → **319.0**
- **Source benchmark:** Adapted from the public [Skill2Env](https://hub.harborframework.com/orgs/skill2env/datasets/skill2env) corpus (`skill2env/task_eas-update-insights_myqi64cq@1`, delivered as a standalone replayable Linux script; not an official S2EBench leaderboard score).
- **Back to overview:** [All 41 tasks](../../../../README.md#all-41-tasks-sorted-by-paired-cost-change)

## Delivered scripts (Native Shell vs. `afdata`)

| Platform | Model | Pass (Native → `afdata`) | Cost (Native → `afdata`) | Thinking Tokens | Lines | Scripts |
|---|---|---:|---:|---:|---:|---|
| Linux Bash | Claude Haiku 5.5 | PASS → FAIL | $0.02267 → **$0.01775** | 23,022 → **12,044** | 320 → **145** | [`plain.sh`](linux-bash/claude-haiku-5.5/plain.sh) vs [`afdata.sh`](linux-bash/claude-haiku-5.5/afdata.sh) |
| Linux Bash | DeepSeek V4.1 Flash | PASS → **PASS** | $0.00409 → **$0.00708** | 6,561 → **12,890** | 474 → **355** | [`plain.sh`](linux-bash/deepseek-v4.1-flash/plain.sh) vs [`afdata.sh`](linux-bash/deepseek-v4.1-flash/afdata.sh) |
| Linux Bash | GPT-6 Luna | PASS → **PASS** | $0.00826 → **$0.03453** | 4,948 → **12,941** | 199 → **283** | [`plain.sh`](linux-bash/gpt-6-luna/plain.sh) vs [`afdata.sh`](linux-bash/gpt-6-luna/afdata.sh) |

## Task prompt (verbatim)

```text
# Compare SignalRoute channel adoption

I’m preparing the runtime `3.4.0` migration review for SignalRoute. From the Expo project in `/workspace`, use the local EAS CLI to compare `production` and `staging` for the seven-day UTC window `[2026-08-06T00:00:00.000Z, 2026-08-13T00:00:00.000Z)`.

Please save the unmodified channel-insights JSON as `out/evidence/production.json` and `out/evidence/staging.json`, then create the reproducible adoption report at `out/channel-adoption.json`. Follow `docs/adoption-report-contract.md` and the metric guidance in `docs/operator-brief.md`.

The report needs to show the embedded-versus-observed-OTA split for each channel, the most popular update with its platform, the observed OTA trend, which channel is further along, and whether either channel is still mostly embedded. Keep the top-N and cross-platform counting limitations explicit and trace every finding to the saved command evidence.


Work directly in the Linux workspace. Produce the requested files now.
Use only Bash builtins and commands on PATH. No Python, other interpreters,
absolute executable paths, PATH changes, installations or network access.
Use the tools to inspect inputs and test your work before finishing.

Also write the complete reproducible solution as solution.sh in the
working directory, with no arguments. Only this one Bash file will be submitted. It will be
run with /bin/bash solution.sh in a fresh copy of the original workspace, without your scratch
files. Include all SQL and any generated helpers in that file. Run it yourself before submitting.
You may inspect results and revise autonomously. Your final message submits it. Repair missing scripts or failed public execution while the inference budget lasts. No hidden test feedback.
Do not assume a particular JSON layout or key order. Keep your final message short.
```
